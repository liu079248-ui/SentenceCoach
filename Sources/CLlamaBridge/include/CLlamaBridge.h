#pragma once

#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct CLlamaHandle CLlamaHandle;

/// Returns true if llama.framework can be dynamically loaded on this machine.
bool cllama_is_framework_available(void);

/// Loads a GGUF model from `model_path` with Metal offload (`n_gpu_layers`, -1 for all) and `n_ctx`.
/// Returns NULL on failure and writes a human-readable error into `err_buf`.
CLlamaHandle *cllama_create(
    const char *model_path,
    int32_t n_gpu_layers,
    uint32_t n_ctx,
    char *err_buf,
    int32_t err_buf_len
);

void cllama_destroy(CLlamaHandle *handle);

/// Callback invoked with the accumulated UTF-8 output buffer after each decoded token.
typedef void (*cllama_stream_callback_t)(const char *text, int32_t text_len, void *user_data);

/// Generates text from `prompt`, optionally constrained by a GBNF `grammar_str` (with root rule `"root"`).
/// Returns number of UTF-8 bytes written to `out_buf` (>= 0), or -1 on error.
int32_t cllama_generate(
    CLlamaHandle *handle,
    const char *prompt,
    const char *grammar_str,
    int32_t max_tokens,
    float temperature,
    int32_t top_k,
    float top_p,
    char *out_buf,
    int32_t out_buf_len,
    char *err_buf,
    int32_t err_buf_len
);

/// Same as `cllama_generate`, additionally invoking `on_token` with the accumulated UTF-8 buffer
/// after each decoded token so UI overlays can stream partial translations live.
int32_t cllama_generate_stream(
    CLlamaHandle *handle,
    const char *prompt,
    const char *grammar_str,
    int32_t max_tokens,
    float temperature,
    int32_t top_k,
    float top_p,
    char *out_buf,
    int32_t out_buf_len,
    char *err_buf,
    int32_t err_buf_len,
    cllama_stream_callback_t on_token,
    void *user_data
);

/// Requests cooperative cancellation of any in-flight `cllama_generate` call on `handle`.
void cllama_cancel(CLlamaHandle *handle);

/// Marks `handle` as permanently shutting down and cancels any in-flight generation.
/// Unlike `cllama_cancel`, this flag is never cleared by subsequent `cllama_generate` calls,
/// preventing a racing generation from entering decode after shutdown has begun.
void cllama_begin_shutdown(CLlamaHandle *handle);

/// Releases global llama.cpp backend tables (safe to invoke once at final process exit
/// after all `CLlamaHandle` instances have been destroyed).
void cllama_backend_free(void);

#ifdef __cplusplus
}
#endif
