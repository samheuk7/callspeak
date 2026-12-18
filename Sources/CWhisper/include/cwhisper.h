// Small C interface over whisper.cpp for the offline live-caption backend.
//
// libwhisper is loaded at runtime with dlopen, so the app builds and runs without it
// (captions then fall back to Apple Speech). All struct layouts stay on the C side,
// compiled against the whisper.cpp headers in ../whisper that match the bundled library.
#ifndef CWHISPER_H
#define CWHISPER_H

#ifdef __cplusplus
extern "C" {
#endif

typedef struct cw_asr cw_asr;
typedef struct cw_vad cw_vad;

/// Samples per VAD window at 16 kHz (32 ms).
#define CW_VAD_WINDOW 512

/// Loads libwhisper from the first path that opens and resolves every needed symbol.
/// Returns 1 on success (also when already loaded), 0 otherwise.
int cw_library_load(const char *const *paths, int count);

/// whisper.cpp version string of the loaded library, or "" when not loaded.
const char *cw_library_version(void);

/// Loads a ggml Whisper model on the CPU. NULL on failure.
cw_asr *cw_asr_create(const char *model_path, int n_threads);

/// Transcribes 16 kHz mono float samples. `language` is e.g. "ko" or "en".
/// `audio_ctx` 0 uses the full 30 s encoder context; a smaller value is faster (for partials).
/// `fallback` != 0 enables Whisper's temperature fallback.
/// Returns a malloc'd UTF-8 string (free with cw_string_free), or NULL on failure.
char *cw_asr_transcribe(cw_asr *asr, const float *samples, int n_samples,
                        const char *language, int audio_ctx, int fallback);

void cw_asr_free(cw_asr *asr);

/// Loads a ggml Silero VAD model. NULL on failure.
cw_vad *cw_vad_create(const char *model_path);

/// Speech probability (0..1) of exactly CW_VAD_WINDOW samples; keeps the LSTM state between
/// calls (streaming). Returns -1 on failure.
float cw_vad_probability(cw_vad *vad, const float *window);

/// Clears the LSTM state (between unrelated audio streams).
void cw_vad_reset(cw_vad *vad);

void cw_vad_free(cw_vad *vad);

void cw_string_free(char *text);

#ifdef __cplusplus
}
#endif

#endif
