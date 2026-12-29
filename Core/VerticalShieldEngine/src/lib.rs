mod scriptlets;

use std::collections::HashSet;
use std::ffi::{CStr, CString};
use std::os::raw::c_char;
use std::panic::{self, AssertUnwindSafe};
use std::ptr;

use adblock::content_blocking::{CbRule, CbType};
use adblock::cosmetic_filter_cache::ProceduralOrActionFilter;
use adblock::lists::{FilterFormat, FilterSet, ParseOptions};
use adblock::resources::Resource;
use adblock::Engine;
use serde::{Deserialize, Serialize};

const DEFAULT_MAX_RULES_PER_CHUNK: usize = 140_000;
const WEBKIT_HARD_MAX_RULES_PER_LIST: usize = 150_000;

pub struct VerticalShieldEngineHandle {
    engine: Engine,
}

#[derive(Deserialize)]
#[serde(untagged)]
enum FilterListInput {
    Text(String),
    Detailed {
        text: String,
        #[serde(default)]
        hosts: bool,
    },
}

impl FilterListInput {
    fn into_parts(self) -> (String, ParseOptions) {
        match self {
            FilterListInput::Text(text) => (text, ParseOptions::default()),
            FilterListInput::Detailed { text, hosts } => (
                text,
                ParseOptions {
                    format: if hosts {
                        FilterFormat::Hosts
                    } else {
                        FilterFormat::Standard
                    },
                    ..ParseOptions::default()
                },
            ),
        }
    }
}

#[derive(Serialize)]
struct ContentBlockingChunksOutput {
    chunks: Vec<String>,
    total_rules: usize,
    converted_filters: usize,
    chunk_count: usize,
}

#[derive(Serialize)]
struct CssStyleRule {
    selector: String,
    style: String,
}

#[derive(Serialize)]
struct CosmeticResourcesOutput {
    hide_selectors: Vec<String>,
    style_rules: Vec<CssStyleRule>,
    procedural_actions: Vec<String>,
    exceptions: Vec<String>,
    injected_script: String,
    generichide: bool,
}

fn cstr_to_str<'a>(ptr: *const c_char, name: &str) -> Result<&'a str, String> {
    if ptr.is_null() {
        return Err(format!("{name} must not be null"));
    }
    unsafe { CStr::from_ptr(ptr) }
        .to_str()
        .map_err(|e| format!("{name} is not valid UTF-8: {e}"))
}

fn write_cstring(slot: *mut *mut c_char, value: String) {
    if slot.is_null() {
        return;
    }
    let sanitized = if value.as_bytes().contains(&0) {
        value.replace('\0', "")
    } else {
        value
    };
    if let Ok(c) = CString::new(sanitized) {
        unsafe {
            *slot = c.into_raw();
        }
    }
}

fn clear_ptr<T>(slot: *mut *mut T) {
    if !slot.is_null() {
        unsafe {
            *slot = ptr::null_mut();
        }
    }
}

fn parse_filter_set(lists_json: &str, debug: bool) -> Result<FilterSet, String> {
    let inputs: Vec<FilterListInput> =
        serde_json::from_str(lists_json).map_err(|e| format!("Invalid lists JSON: {e}"))?;
    let mut filter_set = FilterSet::new(debug);
    for input in inputs {
        let (text, opts) = input.into_parts();
        filter_set.add_filter_list(text, opts);
    }
    Ok(filter_set)
}

fn load_resources(engine: &mut Engine, extra_resources_json: Option<&str>) -> Result<(), String> {
    let mut resources = scriptlets::core_scriptlet_resources();
    if let Some(raw) = extra_resources_json {
        let trimmed = raw.trim();
        if !trimmed.is_empty() && trimmed != "null" {
            let extra: Vec<Resource> = serde_json::from_str(trimmed)
                .map_err(|e| format!("Invalid extra resources JSON: {e}"))?;
            resources.extend(extra);
        }
    }
    engine.use_resources(resources);
    Ok(())
}

pub fn compile_content_blocking_chunks_impl(
    lists_json: &str,
    max_rules_per_chunk: usize,
) -> Result<String, String> {
    let limit = if max_rules_per_chunk == 0 {
        DEFAULT_MAX_RULES_PER_CHUNK
    } else {
        max_rules_per_chunk.min(WEBKIT_HARD_MAX_RULES_PER_LIST)
    };

    let filter_set = parse_filter_set(lists_json, true)?;
    let (rules, used_filters) = filter_set
        .into_content_blocking()
        .map_err(|_| "Failed to convert filter set to content blocking rules".to_string())?;

    if rules.is_empty() {
        let empty = ContentBlockingChunksOutput {
            chunks: vec!["[]".to_string()],
            total_rules: 0,
            converted_filters: 0,
            chunk_count: 1,
        };
        return serde_json::to_string(&empty).map_err(|e| e.to_string());
    }

    if rules.len() <= limit {
        let json = serde_json::to_string(&rules).map_err(|e| e.to_string())?;
        let out = ContentBlockingChunksOutput {
            chunks: vec![json],
            total_rules: rules.len(),
            converted_filters: used_filters.len(),
            chunk_count: 1,
        };
        return serde_json::to_string(&out).map_err(|e| e.to_string());
    }

    let total_rules = rules.len();

    // Separate `ignore-previous-rules` exceptions from blocking/CSS rules so each
    // WKContentRuleList chunk retains exception semantics (ignore-previous-rules in WebKit
    // only applies to rules preceding it within the same WKContentRuleList).
    let mut base_rules: Vec<CbRule> = Vec::with_capacity(total_rules);
    let mut ignore_rules: Vec<CbRule> = Vec::new();
    for rule in rules {
        if matches!(rule.action.typ, CbType::IgnorePreviousRules) {
            ignore_rules.push(rule);
        } else {
            base_rules.push(rule);
        }
    }

    let mut chunks: Vec<String> = Vec::new();
    if ignore_rules.len() >= limit {
        // Pathological edge case where exceptions alone exceed chunk limit: slice uniformly.
        let mut all = base_rules;
        all.extend(ignore_rules);
        for slice in all.chunks(limit) {
            chunks.push(serde_json::to_string(slice).map_err(|e| e.to_string())?);
        }
    } else if base_rules.is_empty() {
        chunks.push(serde_json::to_string(&ignore_rules).map_err(|e| e.to_string())?);
    } else {
        let body_capacity = limit - ignore_rules.len();
        for slice in base_rules.chunks(body_capacity) {
            let mut combined = Vec::with_capacity(slice.len() + ignore_rules.len());
            combined.extend_from_slice(slice);
            combined.extend(ignore_rules.iter().cloned());
            chunks.push(serde_json::to_string(&combined).map_err(|e| e.to_string())?);
        }
    }

    let out = ContentBlockingChunksOutput {
        total_rules,
        converted_filters: used_filters.len(),
        chunk_count: chunks.len(),
        chunks,
    };
    serde_json::to_string(&out).map_err(|e| e.to_string())
}

#[no_mangle]
pub extern "C" fn vs_compile_content_blocking_chunks(
    lists_json: *const c_char,
    max_rules_per_chunk: usize,
    out_result_json: *mut *mut c_char,
    out_error: *mut *mut c_char,
) -> i32 {
    clear_ptr(out_result_json);
    clear_ptr(out_error);

    let res = panic::catch_unwind(AssertUnwindSafe(|| {
        if out_result_json.is_null() {
            return Err("out_result_json must not be null".to_string());
        }
        let lists_str = cstr_to_str(lists_json, "lists_json")?;
        compile_content_blocking_chunks_impl(lists_str, max_rules_per_chunk)
    }));

    match res {
        Ok(Ok(json)) => {
            write_cstring(out_result_json, json);
            0
        }
        Ok(Err(err)) => {
            write_cstring(out_error, err);
            1
        }
        Err(_) => {
            write_cstring(out_error, "Panic inside vs_compile_content_blocking_chunks".to_string());
            2
        }
    }
}

#[no_mangle]
pub extern "C" fn vs_engine_create(
    lists_json: *const c_char,
    extra_resources_json: *const c_char,
    out_error: *mut *mut c_char,
) -> *mut VerticalShieldEngineHandle {
    clear_ptr(out_error);

    let res = panic::catch_unwind(AssertUnwindSafe(|| {
        let lists_str = cstr_to_str(lists_json, "lists_json")?;
        let extra_str = if extra_resources_json.is_null() {
            None
        } else {
            Some(cstr_to_str(extra_resources_json, "extra_resources_json")?)
        };
        let filter_set = parse_filter_set(lists_str, false)?;
        let mut engine = Engine::new_with_filter_set(filter_set);
        load_resources(&mut engine, extra_str)?;
        Ok::<_, String>(Box::into_raw(Box::new(VerticalShieldEngineHandle { engine })))
    }));

    match res {
        Ok(Ok(ptr)) => ptr,
        Ok(Err(err)) => {
            write_cstring(out_error, err);
            ptr::null_mut()
        }
        Err(_) => {
            write_cstring(out_error, "Panic inside vs_engine_create".to_string());
            ptr::null_mut()
        }
    }
}

#[no_mangle]
pub extern "C" fn vs_engine_serialize(
    engine: *const VerticalShieldEngineHandle,
    out_bytes: *mut *mut u8,
    out_len: *mut usize,
    out_error: *mut *mut c_char,
) -> i32 {
    clear_ptr(out_bytes);
    if !out_len.is_null() {
        unsafe { *out_len = 0; }
    }
    clear_ptr(out_error);

    let res = panic::catch_unwind(AssertUnwindSafe(|| {
        if engine.is_null() || out_bytes.is_null() || out_len.is_null() {
            return Err("engine, out_bytes, and out_len must not be null".to_string());
        }
        let handle = unsafe { &*engine };
        let bytes = handle.engine.serialize().into_boxed_slice();
        let len = bytes.len();
        let raw = Box::into_raw(bytes) as *mut u8;
        unsafe {
            *out_bytes = raw;
            *out_len = len;
        }
        Ok(())
    }));

    match res {
        Ok(Ok(())) => 0,
        Ok(Err(err)) => {
            write_cstring(out_error, err);
            1
        }
        Err(_) => {
            write_cstring(out_error, "Panic inside vs_engine_serialize".to_string());
            2
        }
    }
}

#[no_mangle]
pub extern "C" fn vs_engine_deserialize(
    bytes: *const u8,
    len: usize,
    extra_resources_json: *const c_char,
    out_error: *mut *mut c_char,
) -> *mut VerticalShieldEngineHandle {
    clear_ptr(out_error);

    let res = panic::catch_unwind(AssertUnwindSafe(|| {
        if bytes.is_null() || len == 0 {
            return Err("Serialized bytes must not be empty".to_string());
        }
        let slice = unsafe { std::slice::from_raw_parts(bytes, len) };
        let extra_str = if extra_resources_json.is_null() {
            None
        } else {
            Some(cstr_to_str(extra_resources_json, "extra_resources_json")?)
        };
        let mut engine = Engine::default();
        engine
            .deserialize(slice)
            .map_err(|e| format!("Engine deserialization failed: {e:?}"))?;
        load_resources(&mut engine, extra_str)?;
        Ok::<_, String>(Box::into_raw(Box::new(VerticalShieldEngineHandle { engine })))
    }));

    match res {
        Ok(Ok(ptr)) => ptr,
        Ok(Err(err)) => {
            write_cstring(out_error, err);
            ptr::null_mut()
        }
        Err(_) => {
            write_cstring(out_error, "Panic inside vs_engine_deserialize".to_string());
            ptr::null_mut()
        }
    }
}

#[no_mangle]
pub extern "C" fn vs_engine_cosmetic_resources(
    engine: *const VerticalShieldEngineHandle,
    url: *const c_char,
    out_json: *mut *mut c_char,
    out_error: *mut *mut c_char,
) -> i32 {
    clear_ptr(out_json);
    clear_ptr(out_error);

    let res = panic::catch_unwind(AssertUnwindSafe(|| {
        if engine.is_null() || out_json.is_null() {
            return Err("engine and out_json must not be null".to_string());
        }
        let url_str = cstr_to_str(url, "url")?;
        let handle = unsafe { &*engine };
        let cosmetic = handle.engine.url_cosmetic_resources(url_str);
        let mut hide_selectors: Vec<String> = cosmetic.hide_selectors.into_iter().collect();
        hide_selectors.sort();
        let mut style_rules: Vec<CssStyleRule> = Vec::new();
        let mut procedural_actions: Vec<String> = Vec::new();
        for raw_action in cosmetic.procedural_actions {
            if let Ok(parsed) = serde_json::from_str::<ProceduralOrActionFilter>(&raw_action) {
                if let Some((selector, style)) = parsed.as_css() {
                    style_rules.push(CssStyleRule { selector, style });
                    continue;
                }
            }
            procedural_actions.push(raw_action);
        }
        style_rules.sort_by(|a, b| a.selector.cmp(&b.selector).then(a.style.cmp(&b.style)));
        procedural_actions.sort();
        let mut exceptions: Vec<String> = cosmetic.exceptions.into_iter().collect();
        exceptions.sort();
        let out = CosmeticResourcesOutput {
            hide_selectors,
            style_rules,
            procedural_actions,
            exceptions,
            injected_script: cosmetic.injected_script,
            generichide: cosmetic.generichide,
        };
        serde_json::to_string(&out).map_err(|e| e.to_string())
    }));

    match res {
        Ok(Ok(json)) => {
            write_cstring(out_json, json);
            0
        }
        Ok(Err(err)) => {
            write_cstring(out_error, err);
            1
        }
        Err(_) => {
            write_cstring(out_error, "Panic inside vs_engine_cosmetic_resources".to_string());
            2
        }
    }
}

#[no_mangle]
pub extern "C" fn vs_engine_hidden_class_id_selectors(
    engine: *const VerticalShieldEngineHandle,
    classes_json: *const c_char,
    ids_json: *const c_char,
    exceptions_json: *const c_char,
    out_json: *mut *mut c_char,
    out_error: *mut *mut c_char,
) -> i32 {
    clear_ptr(out_json);
    clear_ptr(out_error);

    let res = panic::catch_unwind(AssertUnwindSafe(|| {
        if engine.is_null() || out_json.is_null() {
            return Err("engine and out_json must not be null".to_string());
        }
        let classes_str = cstr_to_str(classes_json, "classes_json")?;
        let ids_str = cstr_to_str(ids_json, "ids_json")?;
        let exceptions_str = if exceptions_json.is_null() {
            "[]"
        } else {
            cstr_to_str(exceptions_json, "exceptions_json")?
        };
        let classes: Vec<String> =
            serde_json::from_str(classes_str).map_err(|e| format!("Invalid classes JSON: {e}"))?;
        let ids: Vec<String> =
            serde_json::from_str(ids_str).map_err(|e| format!("Invalid ids JSON: {e}"))?;
        let exceptions: HashSet<String> =
            serde_json::from_str(exceptions_str).map_err(|e| format!("Invalid exceptions JSON: {e}"))?;
        let handle = unsafe { &*engine };
        let selectors = handle.engine.hidden_class_id_selectors(classes, ids, &exceptions);
        serde_json::to_string(&selectors).map_err(|e| e.to_string())
    }));

    match res {
        Ok(Ok(json)) => {
            write_cstring(out_json, json);
            0
        }
        Ok(Err(err)) => {
            write_cstring(out_error, err);
            1
        }
        Err(_) => {
            write_cstring(out_error, "Panic inside vs_engine_hidden_class_id_selectors".to_string());
            2
        }
    }
}

#[no_mangle]
pub extern "C" fn vs_engine_destroy(engine: *mut VerticalShieldEngineHandle) {
    if !engine.is_null() {
        unsafe {
            drop(Box::from_raw(engine));
        }
    }
}

#[no_mangle]
pub extern "C" fn vs_string_free(ptr: *mut c_char) {
    if !ptr.is_null() {
        unsafe {
            drop(CString::from_raw(ptr));
        }
    }
}

#[no_mangle]
pub extern "C" fn vs_bytes_free(ptr: *mut u8, len: usize) {
    if !ptr.is_null() && len > 0 {
        unsafe {
            let slice_ptr = ptr::slice_from_raw_parts_mut(ptr, len);
            drop(Box::from_raw(slice_ptr));
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn assert_send_sync<T: Send + Sync>() {}

    #[test]
    fn engine_is_send_and_sync() {
        assert_send_sync::<Engine>();
        assert_send_sync::<VerticalShieldEngineHandle>();
    }

    #[test]
    fn content_blocking_chunks_preserve_exceptions_within_limit() {
        let mut rules = String::from("@@||allowed.example^$script\n");
        for i in 0..25 {
            rules.push_str(&format!("||tracker{i}.example^\n"));
        }
        let lists = serde_json::to_string(&[rules]).unwrap();
        let out_raw = compile_content_blocking_chunks_impl(&lists, 10).unwrap();
        let parsed: serde_json::Value = serde_json::from_str(&out_raw).unwrap();
        let chunks = parsed["chunks"].as_array().unwrap();
        assert!(chunks.len() > 1, "expected multiple chunks when limit=10");
        for chunk in chunks {
            let cb_rules: Vec<serde_json::Value> =
                serde_json::from_str(chunk.as_str().unwrap()).unwrap();
            assert!(cb_rules.len() <= 10, "chunk exceeded limit: {}", cb_rules.len());
            assert!(
                cb_rules
                    .iter()
                    .any(|r| r["action"]["type"] == "ignore-previous-rules"),
                "every chunk must retain ignore-previous-rules exceptions"
            );
        }
    }

    #[test]
    fn cosmetic_resources_scriptlets_and_serialization_work() {
        let list = [
            "example.com##.sponsored-banner",
            "example.com##+js(set, adsBlocked, true)",
            "example.com#@#.allowed-ad",
            "##.generic-ad-box",
            "@@||example.org^$generichide",
        ]
        .join("\n");
        let lists_c = CString::new(serde_json::to_string(&[list]).unwrap()).unwrap();
        let mut err: *mut c_char = ptr::null_mut();
        let handle = vs_engine_create(lists_c.as_ptr(), ptr::null(), &mut err);
        assert!(!handle.is_null());
        assert!(err.is_null());

        let url_c = CString::new("https://sub.example.com/article").unwrap();
        let mut out_json: *mut c_char = ptr::null_mut();
        let rc = vs_engine_cosmetic_resources(handle, url_c.as_ptr(), &mut out_json, &mut err);
        assert_eq!(rc, 0);
        let json_str = unsafe { CStr::from_ptr(out_json) }.to_str().unwrap();
        let val: serde_json::Value = serde_json::from_str(json_str).unwrap();
        assert!(val["hide_selectors"]
            .as_array()
            .unwrap()
            .iter()
            .any(|v| v == ".sponsored-banner"));
        assert!(!val["generichide"].as_bool().unwrap());
        let script = val["injected_script"].as_str().unwrap();
        assert!(script.contains("verticalScriptletSetConstant"));
        vs_string_free(out_json);

        // Dynamic class/id selector query respects exceptions
        let classes_c = CString::new(r#"["generic-ad-box","allowed-ad"]"#).unwrap();
        let ids_c = CString::new("[]").unwrap();
        let exc_c = CString::new(r#"[".allowed-ad"]"#).unwrap();
        let rc2 = vs_engine_hidden_class_id_selectors(
            handle,
            classes_c.as_ptr(),
            ids_c.as_ptr(),
            exc_c.as_ptr(),
            &mut out_json,
            &mut err,
        );
        assert_eq!(rc2, 0);
        let hidden: Vec<String> =
            serde_json::from_str(unsafe { CStr::from_ptr(out_json) }.to_str().unwrap()).unwrap();
        assert!(hidden.contains(&".generic-ad-box".to_string()));
        assert!(!hidden.contains(&".allowed-ad".to_string()));
        vs_string_free(out_json);

        // Round-trip serialization
        let mut bytes_ptr: *mut u8 = ptr::null_mut();
        let mut bytes_len: usize = 0;
        assert_eq!(vs_engine_serialize(handle, &mut bytes_ptr, &mut bytes_len, &mut err), 0);
        assert!(bytes_len > 0);
        let handle2 = vs_engine_deserialize(bytes_ptr, bytes_len, ptr::null(), &mut err);
        assert!(!handle2.is_null());
        vs_bytes_free(bytes_ptr, bytes_len);
        vs_engine_destroy(handle);

        let rc3 = vs_engine_cosmetic_resources(handle2, url_c.as_ptr(), &mut out_json, &mut err);
        assert_eq!(rc3, 0);
        vs_string_free(out_json);
        vs_engine_destroy(handle2);
    }
}
