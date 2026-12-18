"""Log-mel spectrogram, matching whisper.cpp's log_mel_spectrogram (and OpenAI's audio.py).

16 kHz mono float32 in, (n_mels, n_frames) out. Frames are 10 ms (hop 160) over a 25 ms
periodic Hann window (n_fft 400). Like whisper.cpp, the audio gets a 200-sample reflected
lead-in and is followed by 30 s of silence, and the result is clamped to 8 (log10) below its
maximum and scaled to roughly [-1, 1].

Unlike whisper.cpp, callers usually ask only for the frames they need (`n_frames`): the
silent tail is identical every time, so it is filled in directly instead of transformed.
"""

from __future__ import annotations

import numpy as np

SAMPLE_RATE = 16_000
N_FFT = 400
HOP_LENGTH = 160
CHUNK_SECONDS = 30
N_SAMPLES_CHUNK = SAMPLE_RATE * CHUNK_SECONDS  # 480 000
FRAMES_PER_SECOND = SAMPLE_RATE // HOP_LENGTH  # 100

_SILENT_LOG = -10.0  # log10(1e-10): what an all-zero frame gives

_HANN = (0.5 * (1.0 - np.cos(2.0 * np.pi * np.arange(N_FFT) / N_FFT))).astype(np.float32)


def log_mel_spectrogram(samples: np.ndarray, mel_filters: np.ndarray, n_frames: int | None = None) -> np.ndarray:
    """Returns (n_mels, n_frames) float32. Without n_frames, the full whisper.cpp length
    (audio + 30 s of padding) is produced."""
    x = np.asarray(samples, dtype=np.float32).reshape(-1)
    n_samples = x.size
    pad = N_FFT // 2
    if n_samples < pad + 1:  # whisper.cpp reads samples[1..200] for the reflection
        x = np.concatenate([x, np.zeros(pad + 1 - n_samples, dtype=np.float32)])

    full_len = (n_samples + N_SAMPLES_CHUNK + 2 * pad - N_FFT) // HOP_LENGTH
    total = full_len if n_frames is None else int(n_frames)

    # Frames past this index only see the zero padding.
    n_real = min(full_len, (n_samples + pad) // HOP_LENGTH + 1)
    padded = np.concatenate([
        x[1:pad + 1][::-1],
        x[:n_samples],
        np.zeros(max(0, n_real * HOP_LENGTH + N_FFT - n_samples - pad), dtype=np.float32),
    ])

    n_mels = mel_filters.shape[0]
    log_mel = np.full((n_mels, max(total, n_real)), _SILENT_LOG, dtype=np.float64)
    if n_real > 0:
        frames = np.lib.stride_tricks.sliding_window_view(padded, N_FFT)[::HOP_LENGTH][:n_real]
        spec = np.fft.rfft(frames * _HANN, n=N_FFT, axis=1)
        power = spec.real ** 2 + spec.imag ** 2  # (n_real, 201)
        mel = power @ mel_filters.astype(np.float64).T  # (n_real, n_mels)
        log_mel[:, :n_real] = np.log10(np.maximum(mel, 1e-10)).T

    # The clamp is relative to the maximum of the whole padded spectrogram. The silent padding
    # sits at -10, so the real frames decide it, also when the caller keeps fewer frames.
    peak = max(float(log_mel.max()), _SILENT_LOG)
    out = log_mel[:, :total]
    out = (np.maximum(out, peak - 8.0) + 4.0) / 4.0
    return out.astype(np.float32)
