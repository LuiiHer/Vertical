#ifndef VERTICAL_SHIELD_ENGINE_H
#define VERTICAL_SHIELD_ENGINE_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct VerticalShieldEngineHandle VerticalShieldEngineHandle;

/// Compiles ABP/uBO filter lists into Apple WKContentRuleList JSON chunks,
/// preserving exception rules (`ignore-previous-rules`) per chunk so WebKit
/// rule limits (<= 150,000 rules per list) are respected without breaking exceptions.
///
/// `lists_json` must be a UTF-8 JSON array of either strings or
/// `{"text": "...", "hosts": false}` objects.
/// Returns 0 on success and populates `*out_result_json`; non-zero on error.
int32_t vs_compile_content_blocking_chunks(
    const char *lists_json,
    size_t max_rules_per_chunk,
    char **out_result_json,
    char **out_error
);

/// Creates an adblock-rust engine instance for cosmetic filtering and scriptlet queries.
/// `extra_resources_json` may be NULL or a UTF-8 JSON array of `adblock::resources::Resource`.
VerticalShieldEngineHandle *vs_engine_create(
    const char *lists_json,
    const char *extra_resources_json,
    char **out_error
);

/// Serializes an engine's compiled flatbuffer data for fast cold-start reloading.
int32_t vs_engine_serialize(
    const VerticalShieldEngineHandle *engine,
    uint8_t **out_bytes,
    size_t *out_len,
    char **out_error
);

/// Deserializes a previously serialized engine snapshot and attaches built-in + extra resources.
VerticalShieldEngineHandle *vs_engine_deserialize(
    const uint8_t *bytes,
    size_t len,
    const char *extra_resources_json,
    char **out_error
);

/// Queries URL-specific cosmetic hiding selectors, procedural actions, exceptions,
/// generic-hide state, and scriptlet JS payload for `url`.
int32_t vs_engine_cosmetic_resources(
    const VerticalShieldEngineHandle *engine,
    const char *url,
    char **out_json,
    char **out_error
);

/// Queries generic class/id hiding selectors for observed DOM classes and ids,
/// filtering out any per-site `exceptions_json` returned by `vs_engine_cosmetic_resources`.
int32_t vs_engine_hidden_class_id_selectors(
    const VerticalShieldEngineHandle *engine,
    const char *classes_json,
    const char *ids_json,
    const char *exceptions_json,
    char **out_json,
    char **out_error
);

void vs_engine_destroy(VerticalShieldEngineHandle *engine);
void vs_string_free(char *ptr);
void vs_bytes_free(uint8_t *ptr, size_t len);

#ifdef __cplusplus
}
#endif

#endif /* VERTICAL_SHIELD_ENGINE_H */
