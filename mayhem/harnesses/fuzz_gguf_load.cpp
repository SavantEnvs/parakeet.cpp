// GGUF model / bundle loader through the public C API: header probe
// (bundle_components_json), architecture dispatch (parakeet_capi_load) and the
// named-component loader of a bundle.
#include "common.h"
#include "parakeet_capi.h"

static std::string g_path;

extern "C" int LLVMFuzzerInitialize(int*, char***) {
    ggml_log_set(pk_quiet_log, nullptr);
    g_path = pk_scratch(".gguf");
    return 0;
}

static void query(parakeet_ctx* c) {
    if (!c) return;
    (void)parakeet_capi_model_kind(c);
    (void)parakeet_capi_stream_kind(c);
    (void)parakeet_capi_num_classes(c);
    parakeet_capi_free(c);
}

extern "C" int LLVMFuzzerTestOneInput(const uint8_t* data, size_t size) {
    pk_write(g_path, data, size);
    if (char* j = parakeet_capi_bundle_components_json(g_path.c_str())) parakeet_capi_free_string(j);
    query(parakeet_capi_load(g_path.c_str()));
    query(parakeet_capi_load_component(g_path.c_str(), "vad"));
    query(parakeet_capi_load_component(g_path.c_str(), "asr"));
    return 0;
}
