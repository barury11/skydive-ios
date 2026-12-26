#include "LocalWhisper.h"
#include <whisper/whisper.h>
#include <cstring>

void *local_voice_create(const char *file) try {
    auto params = whisper_context_default_params();
    params.use_gpu = false;
    return whisper_init_from_file_with_params(file, params);
} catch (...) { return nullptr; }

void local_voice_free(void *model) {
    if (model) whisper_free(static_cast<whisper_context *>(model));
}

int32_t local_voice_read(void *model, const float *pcm, int32_t count, char *out, int32_t capacity) try {
    if (!model || !pcm || count < 3200 || count > 16 * 16000 || !out || capacity < 2) return -1;
    auto ctx = static_cast<whisper_context *>(model);
    auto params = whisper_full_default_params(WHISPER_SAMPLING_GREEDY);
    params.language = "pl";
    params.n_threads = 3;
    params.no_context = true;
    params.no_timestamps = true;
    params.single_segment = true;
    params.print_special = params.print_progress = params.print_realtime = params.print_timestamps = false;
    params.suppress_nst = true;
    params.greedy.best_of = 1;
    params.temperature_inc = 0;
    params.max_tokens = 80;
    // Keep the entire utterance plus silence while avoiding 30 seconds of work per command.
    params.audio_ctx = (count < 4*16000 ? 320 : count < 8*16000 ? 544 : 896);
    if (whisper_full(ctx,params,pcm,count) != 0) return -2;
    if (whisper_full_n_segments(ctx) != 1 || whisper_full_get_segment_no_speech_prob(ctx,0) > 0.55f) return 0;
    const auto *text = whisper_full_get_segment_text(ctx,0);
    if (!text || std::strlen(text) >= static_cast<size_t>(capacity)) return 0;
    const auto length = std::strlen(text);
    std::memcpy(out,text,length+1);
    return static_cast<int32_t>(length);
} catch (...) { return -1; }
