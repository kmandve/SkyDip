// Optional offline English decoder. Build separately against the pinned
// qwen-asr release. The parent owns the lifetime and both anonymous pipes.
#include "qwen_asr.h"
#include "qwen_asr_kernels.h"
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/resource.h>

// The pinned library's public file API opens a tokenizer for each call and
// recomputes every hint. Keep a tokenizer and only the immutable text prefix
// for this one model, one vocabulary, one process. No audio goes into it.
// Include the pinned implementation once to use its private segment API.
static void skydip_prefill(qwen_ctx_t *, const float *, int);
#define qwen_decoder_prefill skydip_prefill
#include "qwen_asr.c"
#undef qwen_decoder_prefill

static size_t fixed_len;
static float *fixed_embeds;

static qwen_tokenizer_t *prepare_vocabulary(qwen_ctx_t *ctx) {
    char path[1024];
    int n = snprintf(path, sizeof(path), "%s/vocab.json", ctx->model_dir);
    if (n < 0 || (size_t)n >= sizeof(path)) return NULL;
    qwen_tokenizer_t *tokens = qwen_tokenizer_load(path);
    if (!tokens || prepare_prompt_tokens(ctx, tokens) != 0) return NULL;
    const int dim = ctx->config.dec_hidden;
    if (ctx->n_prompt_tokens < 0 || ctx->n_prompt_tokens > 1024 || dim < 1 || dim > 4096) return NULL;
    fixed_len = PREFIX_HEAD_LEN + ctx->n_prompt_tokens + PREFIX_TAIL_LEN;
    fixed_embeds = calloc(fixed_len * dim, sizeof(float));
    if (!fixed_embeds) return NULL;
    for (int i = 0; i < (int)fixed_len; i++) {
        const int j = i - PREFIX_HEAD_LEN;
        int id = j < 0 ? PROMPT_PREFIX_HEAD[i] : j < ctx->n_prompt_tokens
            ? ctx->prompt_tokens[j] : PROMPT_PREFIX_TAIL[j - ctx->n_prompt_tokens];
        tok_embed_bf16_to_f32(fixed_embeds + (size_t)i * dim, ctx->decoder.tok_embeddings_bf16, id, dim);
    }
    qwen_decoder_prefill(ctx, fixed_embeds, (int)fixed_len);
    if (ctx->kv_cache_len != (int)fixed_len) return NULL;
    return tokens;
}

// transcribe_segment resets kv_cache_len for each independent request. Only
// reuse through the audio-start marker and compare the entire prefix first.
static void skydip_prefill(qwen_ctx_t *ctx, const float *input, int count) {
    size_t size = fixed_len * ctx->config.dec_hidden;
    if (ctx->kv_cache_len != 0 || count <= (int)fixed_len ||
        memcmp(input, fixed_embeds, size * sizeof(float)) != 0) exit(1);
    ctx->kv_cache_len = (int)fixed_len;
    qwen_decoder_prefill(ctx, input + size, count - (int)fixed_len);
    if (ctx->kv_cache_len != count) exit(1);
}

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
    // Resolve BPE tables and prefill before the first audio frame arrives.
    qwen_tokenizer_t *tokens = prepare_vocabulary(model);
    if (!tokens) return 1;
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
        char *text = frames < 4000 ? NULL : transcribe_segment(model, audio, (int)frames, tokens, NULL, 0, NULL);
        free(audio);
        int ok = send_frame(text);
        free(text);
        if (!ok) return 1;
    }
    free(fixed_embeds);
    qwen_tokenizer_free(tokens);
    qwen_free(model);
    return 0;
}
