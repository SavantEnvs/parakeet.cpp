// Speaker registry ("PKSR" binary file): parakeet_capi_speaker_registry_load,
// then the enroll / fingerprint / save / reload path on the loaded registry.
// Input layout: byte 0 = embedding dim to enroll (0..127) and a flag bit,
// the rest = the registry file. The embedding values are derived from the
// input bytes, so each result depends only on the input.
#include "common.h"
#include "parakeet_capi.h"
#include <vector>

static std::string g_in, g_out;

extern "C" int LLVMFuzzerInitialize(int*, char***) {
    ggml_log_set(pk_quiet_log, nullptr);
    g_in = pk_scratch(".bin");
    g_out = pk_scratch(".bin");
    return 0;
}

extern "C" int LLVMFuzzerTestOneInput(const uint8_t* data, size_t size) {
    if (size < 1) return -1;
    const int dim = data[0] & 0x7f;
    const bool fp = data[0] & 0x80;
    pk_write(g_in, data + 1, size - 1);
    parakeet_speaker_registry* reg = parakeet_capi_speaker_registry_load(g_in.c_str());
    if (!reg) return 0;
    (void)parakeet_capi_speaker_registry_size(reg);
    (void)parakeet_capi_speaker_registry_last_error(reg);
    std::string fam = parakeet_capi_speaker_registry_encoder_family(reg);
    std::string wts = parakeet_capi_speaker_registry_encoder_weights(reg);

    std::vector<float> emb((size_t)dim);
    for (int i = 0; i < dim; ++i) emb[(size_t)i] = ((float)data[(1 + i) % size] - 127.5f) / 64.0f;
    const float* e = dim ? emb.data() : nullptr;
    if (fp)
        parakeet_capi_speaker_registry_add_embedding_fp(reg, "fuzz", e, dim,
                                                        fam.empty() ? "voicedetect:x:y:1" : fam.c_str(),
                                                        wts.empty() ? "sha256:0" : wts.c_str());
    else
        parakeet_capi_speaker_registry_add_embedding(reg, "fuzz", e, dim);
    parakeet_capi_speaker_registry_add_embedding(reg, "fuzz", e, dim);
    if (parakeet_capi_speaker_registry_save(reg, g_out.c_str()) == 0) {
        if (parakeet_speaker_registry* r2 = parakeet_capi_speaker_registry_load(g_out.c_str())) {
            (void)parakeet_capi_speaker_registry_size(r2);
            parakeet_capi_speaker_registry_free(r2);
        }
    }
    parakeet_capi_speaker_registry_free(reg);
    return 0;
}
