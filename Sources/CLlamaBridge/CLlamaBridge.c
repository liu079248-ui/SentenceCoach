#include "CLlamaBridge.h"

#include <dlfcn.h>
#include <mach-o/dyld.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/sysctl.h>

// Exact ABI-sized value structs matching llama.framework (b9310 arm64/x86_64).
typedef struct {
    uint64_t words[9]; // 72 bytes (0x48)
} cllama_model_params_t;

typedef struct {
    uint64_t words[18]; // 144 bytes (0x90)
} cllama_context_params_t;

typedef struct {
    uint64_t words[7]; // 56 bytes (0x38)
} cllama_batch_t;

typedef struct {
    bool no_perf;
} cllama_sampler_chain_params_t;

typedef void (*fn_llama_log_set)(void (*cb)(int, const char *, void *), void *user_data);
typedef void (*fn_llama_backend_init)(void);
typedef void (*fn_llama_backend_free)(void);
typedef cllama_model_params_t (*fn_llama_model_default_params)(void);
typedef void *(*fn_llama_model_load_from_file)(const char *path, cllama_model_params_t params);
typedef const void *(*fn_llama_model_get_vocab)(const void *model);
typedef void (*fn_llama_free_model)(void *model);
typedef cllama_context_params_t (*fn_llama_context_default_params)(void);
typedef void *(*fn_llama_init_from_model)(void *model, cllama_context_params_t params);
typedef void (*fn_llama_set_n_threads)(void *ctx, int32_t n_threads, int32_t n_threads_batch);
typedef void (*fn_llama_free)(void *ctx);
typedef void *(*fn_llama_get_memory)(void *ctx);
typedef void (*fn_llama_memory_clear)(void *mem, bool data);
typedef bool (*fn_llama_memory_seq_rm)(void *mem, int32_t seq_id, int32_t p0, int32_t p1);
typedef bool (*fn_llama_vocab_get_add_bos)(const void *vocab);
typedef bool (*fn_llama_vocab_is_eog)(const void *vocab, int32_t token);
typedef int32_t (*fn_llama_vocab_eos)(const void *vocab);
typedef int32_t (*fn_llama_tokenize)(
    const void *vocab,
    const char *text,
    int32_t text_len,
    int32_t *tokens,
    int32_t n_tokens_max,
    bool add_special,
    bool parse_special
);
typedef int32_t (*fn_llama_token_to_piece)(
    const void *vocab,
    int32_t token,
    char *buf,
    int32_t length,
    int32_t lstrip,
    bool special
);
typedef cllama_batch_t (*fn_llama_batch_get_one)(int32_t *tokens, int32_t n_tokens);
typedef int32_t (*fn_llama_decode)(void *ctx, cllama_batch_t batch);
typedef cllama_sampler_chain_params_t (*fn_llama_sampler_chain_default_params)(void);
typedef void *(*fn_llama_sampler_chain_init)(cllama_sampler_chain_params_t params);
typedef void (*fn_llama_sampler_chain_add)(void *chain, void *smpl);
typedef void *(*fn_llama_sampler_init_grammar)(const void *vocab, const char *grammar_str, const char *root);
typedef void *(*fn_llama_sampler_init_penalties)(int32_t n, float repeat, float freq, float present);
typedef void *(*fn_llama_sampler_init_temp)(float t);
typedef void *(*fn_llama_sampler_init_top_k)(int32_t k);
typedef void *(*fn_llama_sampler_init_top_p)(float p, size_t min_keep);
typedef void *(*fn_llama_sampler_init_dist)(uint32_t seed);
typedef void *(*fn_llama_sampler_init_greedy)(void);
typedef int32_t (*fn_llama_sampler_sample)(void *smpl, void *ctx, int32_t idx);
typedef void (*fn_llama_sampler_free)(void *smpl);

typedef struct {
    void *dl;
    fn_llama_log_set log_set;
    fn_llama_backend_init backend_init;
    fn_llama_backend_free backend_free;
    fn_llama_model_default_params model_default_params;
    fn_llama_model_load_from_file model_load_from_file;
    fn_llama_model_get_vocab model_get_vocab;
    fn_llama_free_model free_model;
    fn_llama_context_default_params context_default_params;
    fn_llama_init_from_model init_from_model;
    fn_llama_set_n_threads set_n_threads;
    fn_llama_free free_ctx;
    fn_llama_get_memory get_memory;
    fn_llama_memory_clear memory_clear;
    fn_llama_memory_seq_rm memory_seq_rm;
    fn_llama_vocab_get_add_bos vocab_get_add_bos;
    fn_llama_vocab_is_eog vocab_is_eog;
    fn_llama_vocab_eos vocab_eos;
    fn_llama_tokenize tokenize;
    fn_llama_token_to_piece token_to_piece;
    fn_llama_batch_get_one batch_get_one;
    fn_llama_decode decode;
    fn_llama_sampler_chain_default_params sampler_chain_default_params;
    fn_llama_sampler_chain_init sampler_chain_init;
    fn_llama_sampler_chain_add sampler_chain_add;
    fn_llama_sampler_init_grammar sampler_init_grammar;
    fn_llama_sampler_init_penalties sampler_init_penalties;
    fn_llama_sampler_init_temp sampler_init_temp;
    fn_llama_sampler_init_top_k sampler_init_top_k;
    fn_llama_sampler_init_top_p sampler_init_top_p;
    fn_llama_sampler_init_dist sampler_init_dist;
    fn_llama_sampler_init_greedy sampler_init_greedy;
    fn_llama_sampler_sample sampler_sample;
    fn_llama_sampler_free sampler_free;
} cllama_api_t;

static pthread_once_t g_api_once = PTHREAD_ONCE_INIT;
static cllama_api_t g_api = {0};
static bool g_api_ready = false;

static pthread_mutex_t g_err_mutex = PTHREAD_MUTEX_INITIALIZER;
static char g_last_llama_err[384] = {0};

static void silent_llama_log(int level, const char *text, void *user_data) {
    (void)user_data;
    // GGML_LOG_LEVEL_ERROR == 4
    if (level >= 4 && text && text[0]) {
        pthread_mutex_lock(&g_err_mutex);
        size_t len = strlen(text);
        while (len > 0 && (text[len - 1] == '\n' || text[len - 1] == '\r')) {
            len--;
        }
        if (len > 0) {
            if (len >= sizeof(g_last_llama_err)) {
                len = sizeof(g_last_llama_err) - 1;
            }
            memcpy(g_last_llama_err, text, len);
            g_last_llama_err[len] = '\0';
        }
        pthread_mutex_unlock(&g_err_mutex);
    }
}

static void write_err(char *buf, int32_t len, const char *msg) {
    if (!buf || len <= 0) return;
    pthread_mutex_lock(&g_err_mutex);
    if (g_last_llama_err[0]) {
        snprintf(buf, (size_t)len, "%s (%s)", msg ? msg : "Llama error", g_last_llama_err);
        g_last_llama_err[0] = '\0';
    } else {
        snprintf(buf, (size_t)len, "%s", msg ? msg : "Unknown llama error");
    }
    pthread_mutex_unlock(&g_err_mutex);
}

static int resolve_perf_cores(void) {
    int val = 0;
    size_t sz = sizeof(val);
    if (sysctlbyname("hw.perflevel0.physicalcpu", &val, &sz, NULL, 0) == 0 && val > 0) {
        return val;
    }
    sz = sizeof(val);
    if (sysctlbyname("hw.physicalcpu", &val, &sz, NULL, 0) == 0 && val > 0) {
        return val;
    }
    return 4;
}

static void init_api_once(void) {
    void *dl = NULL;

    // 1. Check relative to current executable (.app/Contents/Frameworks/llama.framework/llama)
    char exec_path[1024] = {0};
    uint32_t exec_sz = sizeof(exec_path);
    if (_NSGetExecutablePath(exec_path, &exec_sz) == 0) {
        char *slash = strrchr(exec_path, '/');
        if (slash) {
            *slash = '\0';
            char bundled[1200];
            snprintf(bundled, sizeof(bundled), "%s/../Frameworks/llama.framework/llama", exec_path);
            dl = dlopen(bundled, RTLD_NOW | RTLD_LOCAL);
            if (!dl) {
                snprintf(bundled, sizeof(bundled), "%s/../Frameworks/llama.framework/Versions/A/llama", exec_path);
                dl = dlopen(bundled, RTLD_NOW | RTLD_LOCAL);
            }
        }
    }

    // 2. Environment override if set
    if (!dl) {
        const char *env_path = getenv("SENTENCE_COACH_LLAMA_DYLIB");
        if (env_path && env_path[0]) {
            dl = dlopen(env_path, RTLD_NOW | RTLD_LOCAL);
        }
    }

    // 3. Fallback to project-local Frameworks/llama.framework (for `swift test` and dev runs)
    if (!dl) {
        dl = dlopen("./Frameworks/llama.framework/Versions/A/llama", RTLD_NOW | RTLD_LOCAL);
    }
    if (!dl) {
        dl = dlopen("Frameworks/llama.framework/llama", RTLD_NOW | RTLD_LOCAL);
    }

    if (!dl) return;

    g_api.dl = dl;
#define LOAD_SYM(field, sym) \
    g_api.field = (fn_##sym)dlsym(dl, #sym); \
    if (!g_api.field) { return; }

    LOAD_SYM(log_set, llama_log_set)
    LOAD_SYM(backend_init, llama_backend_init)
    LOAD_SYM(model_default_params, llama_model_default_params)
    LOAD_SYM(model_load_from_file, llama_model_load_from_file)
    LOAD_SYM(model_get_vocab, llama_model_get_vocab)
    LOAD_SYM(free_model, llama_free_model)
    LOAD_SYM(context_default_params, llama_context_default_params)
    LOAD_SYM(init_from_model, llama_init_from_model)
    LOAD_SYM(free_ctx, llama_free)
    LOAD_SYM(get_memory, llama_get_memory)
    LOAD_SYM(memory_clear, llama_memory_clear)
    LOAD_SYM(vocab_get_add_bos, llama_vocab_get_add_bos)
    LOAD_SYM(vocab_is_eog, llama_vocab_is_eog)
    LOAD_SYM(vocab_eos, llama_vocab_eos)
    LOAD_SYM(tokenize, llama_tokenize)
    LOAD_SYM(token_to_piece, llama_token_to_piece)
    LOAD_SYM(batch_get_one, llama_batch_get_one)
    LOAD_SYM(decode, llama_decode)
    LOAD_SYM(sampler_chain_default_params, llama_sampler_chain_default_params)
    LOAD_SYM(sampler_chain_init, llama_sampler_chain_init)
    LOAD_SYM(sampler_chain_add, llama_sampler_chain_add)
    LOAD_SYM(sampler_init_grammar, llama_sampler_init_grammar)
    LOAD_SYM(sampler_init_penalties, llama_sampler_init_penalties)
    LOAD_SYM(sampler_init_temp, llama_sampler_init_temp)
    LOAD_SYM(sampler_init_top_k, llama_sampler_init_top_k)
    LOAD_SYM(sampler_init_top_p, llama_sampler_init_top_p)
    LOAD_SYM(sampler_init_dist, llama_sampler_init_dist)
    LOAD_SYM(sampler_init_greedy, llama_sampler_init_greedy)
    LOAD_SYM(sampler_sample, llama_sampler_sample)
    LOAD_SYM(sampler_free, llama_sampler_free)
#undef LOAD_SYM

    // Optional symbols; do not fail bridge init if absent in a future build.
    g_api.backend_free = (fn_llama_backend_free)dlsym(dl, "llama_backend_free");
    g_api.set_n_threads = (fn_llama_set_n_threads)dlsym(dl, "llama_set_n_threads");
    g_api.memory_seq_rm = (fn_llama_memory_seq_rm)dlsym(dl, "llama_memory_seq_rm");

    g_api.log_set(silent_llama_log, NULL);
    g_api.backend_init();
    g_api_ready = true;
}

bool cllama_is_framework_available(void) {
    pthread_once(&g_api_once, init_api_once);
    return g_api_ready;
}

struct CLlamaHandle {
    void *model;
    const void *vocab;
    void *ctx;
    uint32_t n_ctx;
    uint32_t n_batch;
    int32_t *cached_tokens;
    int32_t n_cached_tokens;
    int32_t cap_cached_tokens;
    pthread_mutex_t mutex;
    atomic_bool cancelled;
    atomic_bool shutting_down;
};

CLlamaHandle *cllama_create(
    const char *model_path,
    int32_t n_gpu_layers,
    uint32_t n_ctx,
    char *err_buf,
    int32_t err_buf_len
) {
    if (!cllama_is_framework_available()) {
        write_err(err_buf, err_buf_len, "llama.framework could not be loaded.");
        return NULL;
    }
    if (!model_path || !model_path[0]) {
        write_err(err_buf, err_buf_len, "Empty GGUF model path.");
        return NULL;
    }

    // Verified via `otool -arch arm64 -tV -p _llama_model_default_params`:
    // llama.framework already initializes byte 0x10 (`int32_t n_gpu_layers`) to `-1` (100% Metal GPU
    // layer offload), byte 0x14 (`split_mode`) to `1`, and byte 0x41 (`use_mmap`) to `true`.
    // Only override byte 0x10 when an explicit non-negative layer count is requested.
    cllama_model_params_t mparams = g_api.model_default_params();
    if (n_gpu_layers >= 0) {
        memcpy(((uint8_t *)&mparams) + 0x10, &n_gpu_layers, sizeof(int32_t));
    }

    void *model = g_api.model_load_from_file(model_path, mparams);
    if (!model) {
        write_err(err_buf, err_buf_len, "Failed to load GGUF model file.");
        return NULL;
    }

    const void *vocab = g_api.model_get_vocab(model);
    if (!vocab) {
        g_api.free_model(model);
        write_err(err_buf, err_buf_len, "Failed to obtain vocabulary from GGUF model.");
        return NULL;
    }

    // Verified via `otool -arch arm64 -tV -p _llama_context_default_params`:
    //   0x00: uint32_t n_ctx        (set to 1024 by default to save ~50% KV-cache RAM vs 2048)
    //   0x04: uint32_t n_batch      (512 covers ~200-token coach prompts in one single Metal prefill)
    //   0x08: uint32_t n_ubatch     (512)
    //   0x0c: uint32_t n_seq_max    (1)
    //   0x14: int32_t  n_threads    (default 4; NOT 0x10!)
    //   0x18: int32_t  n_threads_batch (default 4)
    //   0x79: bool     offload_kqv  (default true — KV cache on Metal GPU)
    //   0x7b: bool     op_offload   (default true — tensor ops on Metal GPU)
    uint32_t resolved_ctx = n_ctx >= 256 ? n_ctx : 1024;
    uint32_t resolved_batch = resolved_ctx < 512 ? resolved_ctx : 512;
    int32_t perf_cores = (int32_t)resolve_perf_cores();
    int32_t threads = perf_cores > 4 ? 4 : (perf_cores > 0 ? perf_cores : 4);

    cllama_context_params_t cparams = g_api.context_default_params();
    uint32_t *u32 = (uint32_t *)&cparams;
    u32[0] = resolved_ctx;   // n_ctx (1024)
    u32[1] = resolved_batch; // n_batch (512)
    u32[2] = resolved_batch; // n_ubatch (512)
    u32[3] = 1;              // n_seq_max (1)
    int32_t *i32 = (int32_t *)&cparams;
    i32[5] = threads;        // 0x14: n_threads (capped to <=4 so daily CPU usage is untouched)
    i32[6] = threads;        // 0x18: n_threads_batch

    void *ctx = g_api.init_from_model(model, cparams);
    if (!ctx) {
        g_api.free_model(model);
        write_err(err_buf, err_buf_len, "Failed to initialize llama_context.");
        return NULL;
    }
    if (g_api.set_n_threads) {
        g_api.set_n_threads(ctx, threads, threads);
    }

    CLlamaHandle *h = (CLlamaHandle *)calloc(1, sizeof(CLlamaHandle));
    h->model = model;
    h->vocab = vocab;
    h->ctx = ctx;
    h->n_ctx = resolved_ctx;
    h->n_batch = resolved_batch;
    pthread_mutex_init(&h->mutex, NULL);
    atomic_init(&h->cancelled, false);
    atomic_init(&h->shutting_down, false);
    return h;
}

void cllama_destroy(CLlamaHandle *handle) {
    if (!handle) return;
    atomic_store(&handle->shutting_down, true);
    atomic_store(&handle->cancelled, true);
    pthread_mutex_lock(&handle->mutex);
    if (handle->ctx) {
        g_api.free_ctx(handle->ctx);
        handle->ctx = NULL;
    }
    if (handle->model) {
        g_api.free_model(handle->model);
        handle->model = NULL;
    }
    if (handle->cached_tokens) {
        free(handle->cached_tokens);
        handle->cached_tokens = NULL;
        handle->n_cached_tokens = 0;
        handle->cap_cached_tokens = 0;
    }
    pthread_mutex_unlock(&handle->mutex);
    pthread_mutex_destroy(&handle->mutex);
    free(handle);
}

void cllama_cancel(CLlamaHandle *handle) {
    if (!handle) return;
    atomic_store(&handle->cancelled, true);
}

void cllama_begin_shutdown(CLlamaHandle *handle) {
    if (!handle) return;
    atomic_store(&handle->shutting_down, true);
    atomic_store(&handle->cancelled, true);
}

void cllama_backend_free(void) {
    if (g_api_ready && g_api.backend_free) {
        g_api.backend_free();
    }
}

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
) {
    return cllama_generate_stream(
        handle,
        prompt,
        grammar_str,
        max_tokens,
        temperature,
        top_k,
        top_p,
        out_buf,
        out_buf_len,
        err_buf,
        err_buf_len,
        NULL,
        NULL
    );
}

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
) {
    if (!handle || !prompt || !out_buf || out_buf_len <= 1) {
        write_err(err_buf, err_buf_len, "Invalid generation arguments.");
        return -1;
    }

    pthread_mutex_lock(&handle->mutex);
    if (atomic_load(&handle->shutting_down) || !handle->ctx || !handle->model) {
        pthread_mutex_unlock(&handle->mutex);
        write_err(err_buf, err_buf_len, "Shutting down.");
        return -1;
    }
    atomic_store(&handle->cancelled, false);
    out_buf[0] = '\0';

    int32_t prompt_len = (int32_t)strlen(prompt);
    bool add_bos = g_api.vocab_get_add_bos(handle->vocab);
    int32_t cap = prompt_len + 16;
    int32_t *tokens = (int32_t *)malloc((size_t)cap * sizeof(int32_t));
    if (!tokens) {
        pthread_mutex_unlock(&handle->mutex);
        write_err(err_buf, err_buf_len, "Out of memory allocating token buffer.");
        return -1;
    }

    int32_t n_tokens = g_api.tokenize(handle->vocab, prompt, prompt_len, tokens, cap, add_bos, true);
    if (n_tokens < 0) {
        cap = -n_tokens + 8;
        int32_t * grown = (int32_t *)realloc(tokens, (size_t)cap * sizeof(int32_t));
        if (!grown) {
            free(tokens);
            pthread_mutex_unlock(&handle->mutex);
            write_err(err_buf, err_buf_len, "Out of memory growing token buffer.");
            return -1;
        }
        tokens = grown;
        n_tokens = g_api.tokenize(handle->vocab, prompt, prompt_len, tokens, cap, add_bos, true);
    }

    if (n_tokens <= 0) {
        free(tokens);
        pthread_mutex_unlock(&handle->mutex);
        write_err(err_buf, err_buf_len, "Prompt tokenization produced 0 tokens.");
        return -1;
    }

    int32_t max_reserve = (int32_t)handle->n_ctx > 320 ? (int32_t)handle->n_ctx - 256 : (int32_t)(handle->n_ctx / 2);
    int32_t reserve_out = (max_tokens > 0) ? (max_tokens < max_reserve ? max_tokens : max_reserve) : 150;
    int32_t max_prompt = (int32_t)handle->n_ctx - reserve_out - 16;
    int32_t *prompt_ptr = tokens;
    if (n_tokens > max_prompt && max_prompt > 32) {
        prompt_ptr = tokens + (n_tokens - max_prompt);
        n_tokens = max_prompt;
    }

    // Reuse shared system-prompt KV prefix across requests when supported (`llama_memory_seq_rm`),
    // keeping at least 1 trailing prompt token to decode fresh logits.
    void *mem = g_api.get_memory(handle->ctx);
    int32_t common = 0;
    if (mem && g_api.memory_seq_rm && handle->cached_tokens && handle->n_cached_tokens > 0) {
        int32_t max_common = n_tokens - 1;
        if (handle->n_cached_tokens < max_common) {
            max_common = handle->n_cached_tokens;
        }
        while (common < max_common && prompt_ptr[common] == handle->cached_tokens[common]) {
            common++;
        }
    }
    if (mem) {
        if (common > 0 && g_api.memory_seq_rm) {
            if (!g_api.memory_seq_rm(mem, 0, common, -1)) {
                g_api.memory_clear(mem, true);
                common = 0;
            }
        } else {
            g_api.memory_clear(mem, true);
            common = 0;
        }
    } else {
        common = 0;
    }

    // Decode only the uncached prompt suffix in chunks of n_batch
    int32_t offset = common;
    while (offset < n_tokens) {
        if (atomic_load(&handle->cancelled) || atomic_load(&handle->shutting_down)) {
            handle->n_cached_tokens = 0;
            free(tokens);
            pthread_mutex_unlock(&handle->mutex);
            write_err(err_buf, err_buf_len, "Cancelled.");
            return -1;
        }
        int32_t chunk = n_tokens - offset;
        if (chunk > (int32_t)handle->n_batch) {
            chunk = (int32_t)handle->n_batch;
        }
        cllama_batch_t batch = g_api.batch_get_one(prompt_ptr + offset, chunk);
        int32_t rc = g_api.decode(handle->ctx, batch);
        if (rc != 0) {
            if (mem) g_api.memory_clear(mem, true);
            handle->n_cached_tokens = 0;
            free(tokens);
            pthread_mutex_unlock(&handle->mutex);
            write_err(err_buf, err_buf_len, "llama_decode failed during prompt prefill.");
            return -1;
        }
        offset += chunk;
    }

    if (n_tokens > handle->cap_cached_tokens) {
        int32_t new_cap = n_tokens + 64;
        int32_t *buf = (int32_t *)realloc(handle->cached_tokens, (size_t)new_cap * sizeof(int32_t));
        if (buf) {
            handle->cached_tokens = buf;
            handle->cap_cached_tokens = new_cap;
        }
    }
    if (handle->cached_tokens && n_tokens <= handle->cap_cached_tokens) {
        memcpy(handle->cached_tokens, prompt_ptr, (size_t)n_tokens * sizeof(int32_t));
        handle->n_cached_tokens = n_tokens;
    } else {
        handle->n_cached_tokens = 0;
    }
    free(tokens);

    if (atomic_load(&handle->cancelled) || atomic_load(&handle->shutting_down)) {
        pthread_mutex_unlock(&handle->mutex);
        write_err(err_buf, err_buf_len, "Cancelled.");
        return -1;
    }

    // Build sampler chain (penalties -> optional GBNF grammar -> temp/top_k/top_p or greedy)
    cllama_sampler_chain_params_t sparams = g_api.sampler_chain_default_params();
    void *chain = g_api.sampler_chain_init(sparams);
    if (!chain) {
        pthread_mutex_unlock(&handle->mutex);
        write_err(err_buf, err_buf_len, "Failed to create sampler chain.");
        return -1;
    }

    if (temperature > 0.01f) {
        void *pen = g_api.sampler_init_penalties(64, 1.08f, 0.0f, 0.0f);
        if (pen) g_api.sampler_chain_add(chain, pen);
    }

    if (grammar_str && grammar_str[0]) {
        void *gram = g_api.sampler_init_grammar(handle->vocab, grammar_str, "root");
        if (gram) {
            g_api.sampler_chain_add(chain, gram);
        }
    }

    if (temperature > 0.01f) {
        void *stemp = g_api.sampler_init_temp(temperature);
        if (stemp) g_api.sampler_chain_add(chain, stemp);
        if (top_k > 0) {
            void *stk = g_api.sampler_init_top_k(top_k);
            if (stk) g_api.sampler_chain_add(chain, stk);
        }
        if (top_p > 0.0f && top_p < 1.0f) {
            void *stp = g_api.sampler_init_top_p(top_p, 1);
            if (stp) g_api.sampler_chain_add(chain, stp);
        }
        void *sdist = g_api.sampler_init_dist(0x00C0FFEEu);
        if (sdist) g_api.sampler_chain_add(chain, sdist);
    } else {
        void *sgreedy = g_api.sampler_init_greedy();
        if (sgreedy) g_api.sampler_chain_add(chain, sgreedy);
    }

    int32_t written = 0;
    int32_t eos_tok = g_api.vocab_eos(handle->vocab);
    int32_t limit = max_tokens > 0 ? max_tokens : 256;
    int32_t available = (int32_t)handle->n_ctx - n_tokens - 4;
    if (available < 16) available = 16;
    if (limit > available) limit = available;

    for (int32_t step = 0; step < limit; ++step) {
        if (atomic_load(&handle->cancelled) || atomic_load(&handle->shutting_down)) {
            g_api.sampler_free(chain);
            pthread_mutex_unlock(&handle->mutex);
            write_err(err_buf, err_buf_len, "Cancelled.");
            return -1;
        }

        // llama_sampler_sample already accepts the token into every sampler in the chain.
        int32_t tok = g_api.sampler_sample(chain, handle->ctx, -1);
        if (tok == eos_tok || g_api.vocab_is_eog(handle->vocab, tok)) {
            break;
        }

        char piece[256];
        int32_t plen = g_api.token_to_piece(handle->vocab, tok, piece, (int32_t)sizeof(piece), 0, false);
        if (plen > 0) {
            if (written + plen >= out_buf_len) {
                plen = (out_buf_len - 1) - written;
            }
            if (plen > 0) {
                memcpy(out_buf + written, piece, (size_t)plen);
                written += plen;
                out_buf[written] = '\0';
                if (on_token) {
                    on_token(out_buf, written, user_data);
                }
            }
            // Early stop once the first JSON object `{...}` anywhere in `out_buf` closes,
            // even if the model prefixed markdown fences like ```json.
            // Skip JSON early-stop when streaming plain-text reading translations (`on_token != NULL` and no grammar).
            if (!on_token || (grammar_str && grammar_str[0])) {
                int32_t first_brace = 0;
                while (first_brace < written && out_buf[first_brace] != '{') {
                    first_brace++;
                }
                if (first_brace < written) {
                    int depth = 0;
                    bool in_str = false;
                    bool esc = false;
                    for (int32_t k = first_brace; k < written; ++k) {
                        char c = out_buf[k];
                        if (in_str) {
                            if (esc) { esc = false; }
                            else if (c == '\\') { esc = true; }
                            else if (c == '"') { in_str = false; }
                        } else {
                            if (c == '"') in_str = true;
                            else if (c == '{') depth++;
                            else if (c == '}') {
                                depth--;
                                if (depth == 0) {
                                    step = limit; // stop cleanly at closed JSON object
                                    break;
                                }
                            }
                        }
                    }
                    if (step >= limit) break;
                }
            }
        }

        int32_t single_tok = tok;
        cllama_batch_t next_batch = g_api.batch_get_one(&single_tok, 1);
        if (g_api.decode(handle->ctx, next_batch) != 0) {
            break;
        }
    }

    g_api.sampler_free(chain);
    pthread_mutex_unlock(&handle->mutex);
    return written;
}
