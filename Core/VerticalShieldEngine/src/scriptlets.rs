use adblock::resources::{MimeType, PermissionMask, Resource, ResourceType};
use base64::{engine::Engine as _, prelude::BASE64_STANDARD};

fn js_resource(name: &str, aliases: &[&str], source: &str) -> Resource {
    Resource {
        name: name.to_string(),
        aliases: aliases.iter().map(|s| (*s).to_string()).collect(),
        kind: ResourceType::Mime(MimeType::ApplicationJavascript),
        content: BASE64_STANDARD.encode(source.as_bytes()),
        dependencies: Vec::new(),
        permission: PermissionMask::default(),
    }
}

/// Core unprivileged scriptlets implemented cleanly for Vertical Shield.
/// Every function starts at column 0 (`function verticalScriptlet...(...)`) so
/// `adblock-rust` invokes it directly via `+js(name, arg1, ...)`.
pub fn core_scriptlet_resources() -> Vec<Resource> {
    vec![
        js_resource(
            "set-constant.js",
            &["set.js"],
            r#"function verticalScriptletSetConstant(chain, rawValue) {
  if (!chain || typeof chain !== "string") return;
  var value;
  switch (rawValue) {
    case "undefined": value = undefined; break;
    case "false": value = false; break;
    case "true": value = true; break;
    case "null": value = null; break;
    case "emptyObj": value = {}; break;
    case "emptyArr": value = []; break;
    case "noopFunc": value = function() {}; break;
    case "trueFunc": value = function() { return true; }; break;
    case "falseFunc": value = function() { return false; }; break;
    case "noopPromiseResolve": value = function() { return Promise.resolve(); }; break;
    case "noopPromiseReject": value = function() { return Promise.reject(); }; break;
    case "": value = ""; break;
    default:
      if (/^-?\d+(\.\d+)?$/.test(rawValue)) {
        var n = Number(rawValue);
        if (isFinite(n)) { value = n; break; }
      }
      return;
  }
  var parts = chain.split(".");
  var owner = window;
  for (var i = 0; i < parts.length - 1; i++) {
    var seg = parts[i];
    if (!seg || !owner || (typeof owner !== "object" && typeof owner !== "function")) return;
    if (!(seg in owner) || owner[seg] == null) {
      owner[seg] = {};
    }
    owner = owner[seg];
  }
  var leaf = parts[parts.length - 1];
  if (!leaf || !owner || (typeof owner !== "object" && typeof owner !== "function")) return;
  try {
    Object.defineProperty(owner, leaf, {
      configurable: true,
      enumerable: true,
      get: function() { return value; },
      set: function() {}
    });
  } catch (_) {}
}"#,
        ),
        js_resource(
            "abort-on-property-read.js",
            &["aopr.js"],
            r#"function verticalScriptletAbortOnRead(chain) {
  if (!chain || typeof chain !== "string") return;
  var token = "__vsAbort_" + Math.random().toString(36).slice(2);
  var origOnError = window.onerror;
  window.onerror = function(msg) {
    if (typeof msg === "string" && msg.indexOf(token) !== -1) return true;
    return origOnError ? origOnError.apply(this, arguments) : false;
  };
  var parts = chain.split(".");
  var trap = function(obj, idx) {
    if (!obj || (typeof obj !== "object" && typeof obj !== "function")) return;
    var prop = parts[idx];
    if (!prop) return;
    if (idx === parts.length - 1) {
      try {
        Object.defineProperty(obj, prop, {
          configurable: true,
          get: function() { throw new ReferenceError(token); },
          set: function() {}
        });
      } catch (_) {}
      return;
    }
    var cur = obj[prop];
    if (cur && (typeof cur === "object" || typeof cur === "function")) {
      trap(cur, idx + 1);
      return;
    }
    try {
      Object.defineProperty(obj, prop, {
        configurable: true,
        get: function() { return cur; },
        set: function(v) {
          cur = v;
          if (cur && (typeof cur === "object" || typeof cur === "function")) {
            trap(cur, idx + 1);
          }
        }
      });
    } catch (_) {}
  };
  trap(window, 0);
}"#,
        ),
        js_resource(
            "abort-on-property-write.js",
            &["aopw.js"],
            r#"function verticalScriptletAbortOnWrite(chain) {
  if (!chain || typeof chain !== "string") return;
  var token = "__vsAbortW_" + Math.random().toString(36).slice(2);
  var origOnError = window.onerror;
  window.onerror = function(msg) {
    if (typeof msg === "string" && msg.indexOf(token) !== -1) return true;
    return origOnError ? origOnError.apply(this, arguments) : false;
  };
  var parts = chain.split(".");
  var owner = window;
  for (var i = 0; i < parts.length - 1; i++) {
    owner = owner && owner[parts[i]];
    if (!owner) return;
  }
  var leaf = parts[parts.length - 1];
  if (!leaf) return;
  try {
    Object.defineProperty(owner, leaf, {
      configurable: true,
      get: function() { return undefined; },
      set: function() { throw new ReferenceError(token); }
    });
  } catch (_) {}
}"#,
        ),
        js_resource(
            "abort-current-inline-script.js",
            &["acis.js"],
            r#"function verticalScriptletAbortInline(target, needle) {
  if (!target || typeof target !== "string") return;
  var re = null;
  if (typeof needle === "string" && needle.length > 0) {
    try {
      if (needle.length >= 2 && needle[0] === "/" && needle.lastIndexOf("/") > 0) {
        var last = needle.lastIndexOf("/");
        re = new RegExp(needle.slice(1, last), needle.slice(last + 1));
      } else {
        re = new RegExp(needle.replace(/[.*+?^${}()|[\]\\]/g, "\\$&"));
      }
    } catch (_) {}
  }
  var token = "__vsAcis_" + Math.random().toString(36).slice(2);
  var origOnError = window.onerror;
  window.onerror = function(msg) {
    if (typeof msg === "string" && msg.indexOf(token) !== -1) return true;
    return origOnError ? origOnError.apply(this, arguments) : false;
  };
  var parts = target.split(".");
  var owner = window;
  for (var i = 0; i < parts.length - 1; i++) {
    owner = owner && owner[parts[i]];
    if (!owner) return;
  }
  var leaf = parts[parts.length - 1];
  if (!leaf) return;
  var current = owner[leaf];
  try {
    Object.defineProperty(owner, leaf, {
      configurable: true,
      get: function() {
        var cs = document.currentScript;
        if (cs && cs instanceof HTMLScriptElement && cs.src === "") {
          if (!re || re.test(cs.textContent || "")) {
            throw new ReferenceError(token);
          }
        }
        return current;
      },
      set: function(v) { current = v; }
    });
  } catch (_) {}
}"#,
        ),
        js_resource(
            "no-setTimeout-if.js",
            &["nostif.js", "setTimeout-defuser.js"],
            r#"function verticalScriptletNoSetTimeoutIf(needle, delayMatch) {
  var orig = window.setTimeout;
  if (typeof orig !== "function") return;
  var re = null;
  if (typeof needle === "string" && needle.length > 0) {
    try {
      if (needle.length >= 2 && needle[0] === "/" && needle.lastIndexOf("/") > 0) {
        var last = needle.lastIndexOf("/");
        re = new RegExp(needle.slice(1, last), needle.slice(last + 1));
      } else {
        re = new RegExp(needle.replace(/[.*+?^${}()|[\]\\]/g, "\\$&"));
      }
    } catch (_) { return; }
  }
  var wantDelay = delayMatch !== undefined && delayMatch !== "" ? Number(delayMatch) : null;
  window.setTimeout = function(fn, delay) {
    var body = typeof fn === "string" ? fn : (typeof fn === "function" ? String(fn) : "");
    var matchText = !re || re.test(body);
    var matchDelay = wantDelay === null || !isFinite(wantDelay) || Number(delay || 0) === wantDelay;
    if (matchText && matchDelay) {
      return orig.call(this, function() {}, delay);
    }
    return orig.apply(this, arguments);
  };
}"#,
        ),
        js_resource(
            "no-setInterval-if.js",
            &["nosiif.js", "setInterval-defuser.js"],
            r#"function verticalScriptletNoSetIntervalIf(needle, delayMatch) {
  var orig = window.setInterval;
  if (typeof orig !== "function") return;
  var re = null;
  if (typeof needle === "string" && needle.length > 0) {
    try {
      if (needle.length >= 2 && needle[0] === "/" && needle.lastIndexOf("/") > 0) {
        var last = needle.lastIndexOf("/");
        re = new RegExp(needle.slice(1, last), needle.slice(last + 1));
      } else {
        re = new RegExp(needle.replace(/[.*+?^${}()|[\]\\]/g, "\\$&"));
      }
    } catch (_) { return; }
  }
  var wantDelay = delayMatch !== undefined && delayMatch !== "" ? Number(delayMatch) : null;
  window.setInterval = function(fn, delay) {
    var body = typeof fn === "string" ? fn : (typeof fn === "function" ? String(fn) : "");
    var matchText = !re || re.test(body);
    var matchDelay = wantDelay === null || !isFinite(wantDelay) || Number(delay || 0) === wantDelay;
    if (matchText && matchDelay) {
      return orig.call(this, function() {}, delay);
    }
    return orig.apply(this, arguments);
  };
}"#,
        ),
        js_resource(
            "no-requestAnimationFrame-if.js",
            &["norafif.js"],
            r#"function verticalScriptletNoRafIf(needle) {
  var orig = window.requestAnimationFrame;
  if (typeof orig !== "function") return;
  var re = null;
  if (typeof needle === "string" && needle.length > 0) {
    try {
      if (needle.length >= 2 && needle[0] === "/" && needle.lastIndexOf("/") > 0) {
        var last = needle.lastIndexOf("/");
        re = new RegExp(needle.slice(1, last), needle.slice(last + 1));
      } else {
        re = new RegExp(needle.replace(/[.*+?^${}()|[\]\\]/g, "\\$&"));
      }
    } catch (_) { return; }
  }
  window.requestAnimationFrame = function(fn) {
    var body = typeof fn === "function" ? String(fn) : "";
    if (!re || re.test(body)) {
      return orig.call(this, function() {});
    }
    return orig.apply(this, arguments);
  };
}"#,
        ),
        js_resource(
            "noeval.js",
            &["silent-noeval.js"],
            r#"function verticalScriptletNoEval() {
  window.eval = function() {};
}"#,
        ),
        js_resource(
            "nowebrtc.js",
            &[],
            r#"function verticalScriptletNoWebRTC() {
  var noop = function() {};
  window.RTCPeerConnection = noop;
  window.webkitRTCPeerConnection = noop;
  window.mozRTCPeerConnection = noop;
}"#,
        ),
        js_resource(
            "window.open-defuser.js",
            &["nowoif.js"],
            r#"function verticalScriptletWindowOpenDefuser(pattern) {
  var orig = window.open;
  if (typeof orig !== "function") return;
  var re = null;
  if (typeof pattern === "string" && pattern.length > 0) {
    try {
      if (pattern.length >= 2 && pattern[0] === "/" && pattern.lastIndexOf("/") > 0) {
        var last = pattern.lastIndexOf("/");
        re = new RegExp(pattern.slice(1, last), pattern.slice(last + 1));
      } else {
        re = new RegExp(pattern.replace(/[.*+?^${}()|[\]\\]/g, "\\$&"));
      }
    } catch (_) { return; }
  }
  window.open = function(url) {
    var s = typeof url === "string" ? url : "";
    if (!re || re.test(s)) return null;
    return orig.apply(this, arguments);
  };
}"#,
        ),
        js_resource(
            "remove-attr.js",
            &["ra.js"],
            r#"function verticalScriptletRemoveAttr(attrsRaw, selector) {
  if (!attrsRaw) return;
  var attrs = attrsRaw.split(/\s*\|\s*/).filter(Boolean);
  var sel = selector || ("[" + attrs.join("],[") + "]");
  var clean = function() {
    try {
      var nodes = document.querySelectorAll(sel);
      for (var i = 0; i < nodes.length; i++) {
        for (var j = 0; j < attrs.length; j++) {
          nodes[i].removeAttribute(attrs[j]);
        }
      }
    } catch (_) {}
  };
  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", clean, { once: true });
  } else {
    clean();
  }
}"#,
        ),
        js_resource(
            "remove-class.js",
            &["rc.js"],
            r#"function verticalScriptletRemoveClass(classesRaw, selector) {
  if (!classesRaw) return;
  var classes = classesRaw.split(/\s*\|\s*/).filter(Boolean);
  var sel = selector || ("." + classes.join(",."));
  var clean = function() {
    try {
      var nodes = document.querySelectorAll(sel);
      for (var i = 0; i < nodes.length; i++) {
        for (var j = 0; j < classes.length; j++) {
          nodes[i].classList.remove(classes[j]);
        }
      }
    } catch (_) {}
  };
  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", clean, { once: true });
  } else {
    clean();
  }
}"#,
        ),
        js_resource(
            "json-prune.js",
            &[],
            r#"function verticalScriptletJsonPrune(rawPaths, rawNeedles) {
  if (!rawPaths) return;
  var paths = rawPaths.split(/\s+/).filter(Boolean).map(function(p) { return p.split("."); });
  var needles = typeof rawNeedles === "string" && rawNeedles ? rawNeedles.split(/\s+/).filter(Boolean) : [];
  var prune = function(obj, parts, idx) {
    if (!obj || typeof obj !== "object" || idx >= parts.length) return;
    var key = parts[idx];
    if (idx === parts.length - 1) {
      if (key === "*") {
        for (var k in obj) { if (Object.prototype.hasOwnProperty.call(obj, k)) delete obj[k]; }
      } else {
        delete obj[key];
      }
      return;
    }
    if (key === "[]" && Array.isArray(obj)) {
      for (var i = 0; i < obj.length; i++) prune(obj[i], parts, idx + 1);
    } else if (key in obj) {
      prune(obj[key], parts, idx + 1);
    }
  };
  var origParse = JSON.parse;
  JSON.parse = function(text) {
    var out = origParse.apply(this, arguments);
    if (out && typeof out === "object") {
      var s = typeof text === "string" ? text : "";
      var ok = needles.length === 0 || needles.every(function(n) { return s.indexOf(n) !== -1; });
      if (ok) {
        for (var i = 0; i < paths.length; i++) prune(out, paths[i], 0);
      }
    }
    return out;
  };
}"#,
        ),
        js_resource(
            "no-fetch-if.js",
            &[],
            r#"function verticalScriptletNoFetchIf(propsRaw, responseBody) {
  var orig = window.fetch;
  if (typeof orig !== "function") return;
  var needle = typeof propsRaw === "string" ? propsRaw : "";
  var re = null;
  if (needle) {
    try {
      if (needle.length >= 2 && needle[0] === "/" && needle.lastIndexOf("/") > 0) {
        var last = needle.lastIndexOf("/");
        re = new RegExp(needle.slice(1, last), needle.slice(last + 1));
      } else {
        re = new RegExp(needle.replace(/[.*+?^${}()|[\]\\]/g, "\\$&"));
      }
    } catch (_) { return; }
  }
  window.fetch = function(input) {
    var url = typeof input === "string" ? input : (input && input.url ? input.url : "");
    if (!re || re.test(url)) {
      return Promise.resolve(new Response(typeof responseBody === "string" ? responseBody : "", { status: 200 }));
    }
    return orig.apply(this, arguments);
  };
}"#,
        ),
        js_resource(
            "no-xhr-if.js",
            &[],
            r#"function verticalScriptletNoXhrIf(propsRaw) {
  var needle = typeof propsRaw === "string" ? propsRaw : "";
  var re = null;
  if (needle) {
    try {
      if (needle.length >= 2 && needle[0] === "/" && needle.lastIndexOf("/") > 0) {
        var last = needle.lastIndexOf("/");
        re = new RegExp(needle.slice(1, last), needle.slice(last + 1));
      } else {
        re = new RegExp(needle.replace(/[.*+?^${}()|[\]\\]/g, "\\$&"));
      }
    } catch (_) { return; }
  }
  var origOpen = XMLHttpRequest.prototype.open;
  var origSend = XMLHttpRequest.prototype.send;
  XMLHttpRequest.prototype.open = function(method, url) {
    this.__vsBlockedXhr = !re || re.test(String(url || ""));
    return origOpen.apply(this, arguments);
  };
  XMLHttpRequest.prototype.send = function() {
    if (this.__vsBlockedXhr) {
      try {
        Object.defineProperty(this, "readyState", { value: 4 });
        Object.defineProperty(this, "status", { value: 200 });
        Object.defineProperty(this, "responseText", { value: "" });
      } catch (_) {}
      return;
    }
    return origSend.apply(this, arguments);
  };
}"#,
        ),
        js_resource(
            "noop.js",
            &["noopjs", "blank.js"],
            r#"function verticalScriptletNoop() {}"#,
        ),
    ]
}
