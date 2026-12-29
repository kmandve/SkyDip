// Optional offline English decoder. Build separately against the pinned
// qwen-asr release. The parent owns the lifetime and both anonymous pipes.
#include "qwen_asr.h"
#include "qwen_asr_kernels.h"
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/resource.h>

#if __BYTE_ORDER__ != __ORDER_LITTLE_ENDIAN__
#error SkyDip expects little-endian PCM
#endif

static int send_frame(const char *text) {
    size_t n = text ? strlen(text) : 0;
    uint32_t bytes = n <= 4096 ? (uint32_t)n : 0;
    return fwrite(&bytes, 1, 4, stdout) == 4 &&
           (!bytes || fwrite(text, 1, bytes, stdout) == bytes) &&
           fflush(stdout) == 0;
}

int main(int argc, char **argv) {
    if (argc != 2 && !(argc == 3 && !strcmp(argv[2], "--vocabulary"))) return 1;
    struct rlimit no_core = {0, 0};
    if (setrlimit(RLIMIT_CORE, &no_core) != 0) return 1;
    qwen_verbose = 0;
    qwen_set_threads(4);
    qwen_ctx_t *model = qwen_load(argv[1]);
    if (!model || qwen_set_force_language(model, "English") != 0) return 1;
    model->segment_sec = 0;
    if (!send_frame("READY")) return 1;
    if (argc == 3) {
        char prompt[1025] = {0};
        uint32_t length;
        if (fread(&length, 1, 4, stdin) != 4 || !length || length >= sizeof(prompt) ||
            fread(prompt, 1, length, stdin) != length || strlen(prompt) != length ||
            qwen_set_prompt(model, prompt) != 0) return 1;
    }
    // Single, independent holds only. Never prompt with a prior transcript.
    while (1) {
        uint32_t bytes;
        size_t n = fread(&bytes, 1, 4, stdin);
        if (!n && feof(stdin)) break;
        if (n != 4 || !bytes || (bytes & 1u) || bytes > 8 * 16000 * 2) return 1;
        size_t frames = bytes / 2;
        int16_t *raw = malloc(bytes);
        float *audio = malloc(frames * sizeof(float));
        if (!raw || !audio || fread(raw, 1, bytes, stdin) != bytes) return 1;
        for (size_t i = 0; i < frames; i++) audio[i] = raw[i] / 32768.0f;
        free(raw);
        char *text = frames < 4000 ? NULL : qwen_transcribe_audio(model, audio, (int)frames);
        free(audio);
        int ok = send_frame(text);
        free(text);
        if (!ok) return 1;
    }
    qwen_free(model);
    return 0;
}
