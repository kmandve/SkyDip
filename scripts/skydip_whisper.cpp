// Native offline Whisper worker for controlled measurements and local holds.
// The only inputs are a pinned model and anonymous pipes. Every frame is a
// new utterance. No prior transcript or answer key is used as context.
#include "whisper.h"
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <string>
#include <vector>
#include <sys/resource.h>

#if __BYTE_ORDER__ != __ORDER_LITTLE_ENDIAN__
#error SkyDip expects little-endian PCM
#endif

static bool reply(const std::string &text) {
    const auto bytes = uint32_t(text.size() <= 4096 ? text.size() : 0);
    return fwrite(&bytes, 1, 4, stdout) == 4 &&
        (bytes == 0 || fwrite(text.data(), 1, bytes, stdout) == bytes) &&
        fflush(stdout) == 0;
}

int main(int argc, char **argv) {
    if (argc != 2 && !(argc == 3 && !strcmp(argv[2], "--vocabulary"))) return 1;
    rlimit noCore = {0, 0};
    if (setrlimit(RLIMIT_CORE, &noCore) != 0) return 1;
    whisper_log_set([](ggml_log_level, const char *, void *){}, nullptr);
    auto c = whisper_context_default_params();
    auto ctx = whisper_init_from_file_with_params(argv[1], c);
    if (!ctx) return 1;
    auto p = whisper_full_default_params(WHISPER_SAMPLING_GREEDY);
    p.n_threads = 4;
    p.language = "en";
    p.no_context = true;
    p.single_segment = p.no_timestamps = true;
    p.print_special = p.print_progress = p.print_realtime = p.print_timestamps = false;
    p.temperature = p.temperature_inc = 0;
    p.greedy.best_of = 1;
    p.suppress_nst = true;
    if (!reply("READY")) return 1;
    std::string vocabulary;
    if (argc == 3) {
        uint32_t length;
        if (fread(&length, 1, 4, stdin) != 4 || !length || length > 1024) return 1;
        vocabulary.resize(length);
        if (fread(&vocabulary[0], 1, length, stdin) != length ||
            vocabulary.find('\0') != std::string::npos) return 1;
        p.initial_prompt = vocabulary.c_str();
    }
    while (true) {
        uint32_t bytes;
        auto n = fread(&bytes, 1, 4, stdin);
        if (!n && feof(stdin)) break;
        if (n != 4 || !bytes || bytes % 2 || bytes > 8 * 16000 * 2) return 1;
        std::vector<int16_t> raw(bytes / 2);
        if (fread(raw.data(), 1, bytes, stdin) != bytes) return 1;
        std::vector<float> pcm(raw.size());
        for (size_t i = 0; i < raw.size(); ++i) pcm[i] = raw[i] / 32768.0f;
        std::string result;
        if (pcm.size() >= 4000 && whisper_full(ctx, p, pcm.data(), int(pcm.size())) == 0 &&
            whisper_full_n_segments(ctx) == 1) {
            const char *text = whisper_full_get_segment_text(ctx, 0);
            if (text) result = text;
        }
        if (!reply(result)) return 1;
    }
    whisper_free(ctx);
    return 0;
}
