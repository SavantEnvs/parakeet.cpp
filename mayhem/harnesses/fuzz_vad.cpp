// Voice-activity detection on an untrusted WAV file + options JSON, through a
// real VAD model baked into the image (PK_VAD_MODEL: Silero, or the Ultra
// VAD-head slice). Input layout: byte 0 = length L of the options JSON, then
// L bytes of options JSON (L == 0: NULL, all defaults), then the WAV file. The WAV bytes after the header are also fed as raw PCM to
// vad_pcm_json and (Silero) the streaming VAD. The model context is loaded
// once and only read afterwards; streams are created and freed per input.
#include "common.h"
#include "parakeet_capi.h"
#include <vector>

#ifndef PK_VAD_MODEL
#error "define PK_VAD_MODEL"
#endif

static std::string g_wav;
static parakeet_ctx* g_ctx;
static bool g_silero;

extern "C" int LLVMFuzzerInitialize(int*, char***) {
    ggml_log_set(pk_quiet_log, nullptr);
    g_wav = pk_scratch(".wav");
    const std::string m = pk_model_path(PK_VAD_MODEL);
    g_ctx = parakeet_capi_load(m.c_str());
    if (!g_ctx) { fprintf(stderr, "cannot load %s\n", m.c_str()); abort(); }
    g_silero = parakeet_capi_model_kind(g_ctx) == PARAKEET_MODEL_KIND_VAD;
    if (!g_silero) parakeet_capi_set_concurrency(g_ctx, 1, 1);
    return 0;
}

extern "C" int LLVMFuzzerTestOneInput(const uint8_t* data, size_t size) {
    if (size < 1) return -1;
    const size_t ol = data[0] < size - 1 ? data[0] : size - 1;
    const std::string opts((const char*)data + 1, ol);
    const uint8_t* wav = data + 1 + ol;
    const size_t wn = size - 1 - ol;
    const char* o = ol ? opts.c_str() : nullptr;
    pk_write(g_wav, wav, wn);
    if (char* j = parakeet_capi_vad_path_json(g_ctx, g_wav.c_str(), o)) parakeet_capi_free_string(j);

    // Raw 16-bit PCM view of the bytes after a canonical 44-byte header, capped at 3 s.
    std::vector<float> pcm;
    for (size_t i = 44; i + 1 < wn && pcm.size() < 48000; i += 2)
        pcm.push_back((float)(int16_t)(wav[i] | (wav[i + 1] << 8)) / 32768.0f);
    if (char* j = parakeet_capi_vad_pcm_json(g_ctx, pcm.data(), (int)pcm.size(), 16000, o))
        parakeet_capi_free_string(j);
    if (g_silero) {
        if (parakeet_vad_stream* s = parakeet_capi_vad_stream_begin(g_ctx, 16000, o)) {
            const int half = (int)pcm.size() / 2;
            if (char* j = parakeet_capi_vad_stream_feed_json(s, pcm.data(), half, 0)) parakeet_capi_free_string(j);
            if (char* j = parakeet_capi_vad_stream_feed_json(s, pcm.data() + half, (int)pcm.size() - half, 1))
                parakeet_capi_free_string(j);
            parakeet_capi_vad_stream_free(s);
        }
    }
    return 0;
}
