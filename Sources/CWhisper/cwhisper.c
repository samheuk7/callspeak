// See include/cwhisper.h. Compiled into the app; resolves whisper.cpp symbols with dlsym.
#include "cwhisper.h"
#include "whisper/whisper.h"

#include <dlfcn.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef struct whisper_context_params (*fn_context_default_params)(void);
typedef struct whisper_context *(*fn_init_from_file)(const char *, struct whisper_context_params);
typedef void (*fn_free)(struct whisper_context *);
typedef struct whisper_full_params (*fn_full_default_params)(enum whisper_sampling_strategy);
typedef int (*fn_full)(struct whisper_context *, struct whisper_full_params, const float *, int);
typedef int (*fn_full_n_segments)(struct whisper_context *);
typedef const char *(*fn_full_get_segment_text)(struct whisper_context *, int);
typedef struct whisper_vad_context_params (*fn_vad_default_context_params)(void);
typedef struct whisper_vad_context *(*fn_vad_init)(const char *, struct whisper_vad_context_params);
typedef bool (*fn_vad_detect_no_reset)(struct whisper_vad_context *, const float *, int);
typedef void (*fn_vad_reset_state)(struct whisper_vad_context *);
typedef int (*fn_vad_n_probs)(struct whisper_vad_context *);
typedef float *(*fn_vad_probs)(struct whisper_vad_context *);
typedef void (*fn_vad_free)(struct whisper_vad_context *);
typedef void (*fn_log_set)(ggml_log_callback, void *);
typedef const char *(*fn_version)(void);

static struct {
    void *handle;
    fn_context_default_params context_default_params;
    fn_init_from_file init_from_file;
    fn_free free_ctx;
    fn_full_default_params full_default_params;
    fn_full full;
    fn_full_n_segments full_n_segments;
    fn_full_get_segment_text full_get_segment_text;
    fn_vad_default_context_params vad_default_context_params;
    fn_vad_init vad_init;
    fn_vad_detect_no_reset vad_detect_no_reset;
    fn_vad_reset_state vad_reset_state;
    fn_vad_n_probs vad_n_probs;
    fn_vad_probs vad_probs;
    fn_vad_free vad_free;
    fn_log_set log_set;
    fn_version version;
} W;

static pthread_mutex_t load_lock = PTHREAD_MUTEX_INITIALIZER;

struct cw_asr {
    struct whisper_context *ctx;
    int n_threads;
};

struct cw_vad {
    struct whisper_vad_context *ctx;
};

// whisper.cpp logs every VAD call at INFO level; keep only warnings and errors.
static void cw_log(enum ggml_log_level level, const char *text, void *user_data) {
    (void)user_data;
    if (level == GGML_LOG_LEVEL_WARN || level == GGML_LOG_LEVEL_ERROR) {
        fprintf(stderr, "[whisper.cpp] %s", text);
    }
}

#define LOAD_SYM(field, name)                                            \
    do {                                                                 \
        *(void **)(&W.field) = dlsym(handle, name);                      \
        if (!W.field) {                                                  \
            fprintf(stderr, "[CallSpeak] whisper.cpp symbol missing: %s\n", name); \
            ok = 0;                                                      \
        }                                                                \
    } while (0)

static int resolve_all(void *handle) {
    int ok = 1;
    LOAD_SYM(context_default_params, "whisper_context_default_params");
    LOAD_SYM(init_from_file, "whisper_init_from_file_with_params");
    LOAD_SYM(free_ctx, "whisper_free");
    LOAD_SYM(full_default_params, "whisper_full_default_params");
    LOAD_SYM(full, "whisper_full");
    LOAD_SYM(full_n_segments, "whisper_full_n_segments");
    LOAD_SYM(full_get_segment_text, "whisper_full_get_segment_text");
    LOAD_SYM(vad_default_context_params, "whisper_vad_default_context_params");
    LOAD_SYM(vad_init, "whisper_vad_init_from_file_with_params");
    LOAD_SYM(vad_detect_no_reset, "whisper_vad_detect_speech_no_reset");
    LOAD_SYM(vad_reset_state, "whisper_vad_reset_state");
    LOAD_SYM(vad_n_probs, "whisper_vad_n_probs");
    LOAD_SYM(vad_probs, "whisper_vad_probs");
    LOAD_SYM(vad_free, "whisper_vad_free");
    LOAD_SYM(log_set, "whisper_log_set");
    LOAD_SYM(version, "whisper_version");
    return ok;
}

int cw_library_load(const char *const *paths, int count) {
    pthread_mutex_lock(&load_lock);
    if (W.handle) {
        pthread_mutex_unlock(&load_lock);
        return 1;
    }
    for (int i = 0; i < count; i++) {
        if (!paths[i]) continue;
        void *handle = dlopen(paths[i], RTLD_NOW | RTLD_LOCAL);
        if (!handle) {
            const char *err = dlerror();
            fprintf(stderr, "[CallSpeak] dlopen failed for %s: %s\n", paths[i], err ? err : "unknown error");
            continue;
        }
        if (resolve_all(handle)) {
            W.handle = handle;
            W.log_set(cw_log, NULL);
            break;
        }
        memset(&W, 0, sizeof(W));
        dlclose(handle);
    }
    int loaded = W.handle != NULL;
    pthread_mutex_unlock(&load_lock);
    return loaded;
}

const char *cw_library_version(void) {
    return W.handle ? W.version() : "";
}

cw_asr *cw_asr_create(const char *model_path, int n_threads) {
    if (!W.handle || !model_path) return NULL;
    struct whisper_context_params cparams = W.context_default_params();
    cparams.use_gpu = false;
    struct whisper_context *ctx = W.init_from_file(model_path, cparams);
    if (!ctx) return NULL;
    cw_asr *asr = calloc(1, sizeof(cw_asr));
    if (!asr) {
        W.free_ctx(ctx);
        return NULL;
    }
    asr->ctx = ctx;
    asr->n_threads = n_threads > 0 ? n_threads : 2;
    return asr;
}

char *cw_asr_transcribe(cw_asr *asr, const float *samples, int n_samples,
                        const char *language, int audio_ctx, int fallback) {
    if (!asr || !samples || n_samples <= 0) return NULL;
    struct whisper_full_params p = W.full_default_params(WHISPER_SAMPLING_GREEDY);
    p.n_threads = asr->n_threads;
    p.language = language ? language : "ko";
    p.detect_language = false;
    p.translate = false;
    p.no_context = true;
    p.no_timestamps = true;
    p.single_segment = true;
    p.print_special = false;
    p.print_progress = false;
    p.print_realtime = false;
    p.print_timestamps = false;
    p.suppress_blank = true;
    p.suppress_nst = true;
    p.audio_ctx = audio_ctx > 0 ? audio_ctx : 0;
    if (!fallback) p.temperature_inc = 0.0f;

    if (W.full(asr->ctx, p, samples, n_samples) != 0) return NULL;

    size_t cap = 256, len = 0;
    char *out = malloc(cap);
    if (!out) return NULL;
    out[0] = '\0';
    int n = W.full_n_segments(asr->ctx);
    for (int i = 0; i < n; i++) {
        const char *seg = W.full_get_segment_text(asr->ctx, i);
        if (!seg) continue;
        size_t add = strlen(seg);
        if (len + add + 1 > cap) {
            while (len + add + 1 > cap) cap *= 2;
            char *grown = realloc(out, cap);
            if (!grown) {
                free(out);
                return NULL;
            }
            out = grown;
        }
        memcpy(out + len, seg, add + 1);
        len += add;
    }
    return out;
}

void cw_asr_free(cw_asr *asr) {
    if (!asr) return;
    if (asr->ctx && W.handle) W.free_ctx(asr->ctx);
    free(asr);
}

cw_vad *cw_vad_create(const char *model_path) {
    if (!W.handle || !model_path) return NULL;
    struct whisper_vad_context_params vparams = W.vad_default_context_params();
    vparams.n_threads = 1;
    vparams.use_gpu = false;
    struct whisper_vad_context *ctx = W.vad_init(model_path, vparams);
    if (!ctx) return NULL;
    cw_vad *vad = calloc(1, sizeof(cw_vad));
    if (!vad) {
        W.vad_free(ctx);
        return NULL;
    }
    vad->ctx = ctx;
    W.vad_reset_state(ctx);
    return vad;
}

float cw_vad_probability(cw_vad *vad, const float *window) {
    if (!vad || !window) return -1.0f;
    if (!W.vad_detect_no_reset(vad->ctx, window, CW_VAD_WINDOW)) return -1.0f;
    if (W.vad_n_probs(vad->ctx) < 1) return -1.0f;
    return W.vad_probs(vad->ctx)[0];
}

void cw_vad_reset(cw_vad *vad) {
    if (vad && W.handle) W.vad_reset_state(vad->ctx);
}

void cw_vad_free(cw_vad *vad) {
    if (!vad) return;
    if (vad->ctx && W.handle) W.vad_free(vad->ctx);
    free(vad);
}

void cw_string_free(char *text) {
    free(text);
}
