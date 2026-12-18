"""Small streaming DSP helpers for live captions (numpy only)."""

from __future__ import annotations

import math

import numpy as np

TARGET_SAMPLE_RATE = 16_000


def to_mono(block: np.ndarray) -> np.ndarray:
    data = np.asarray(block, dtype=np.float32)
    if data.ndim == 2:
        data = data.mean(axis=1) if data.shape[1] > 1 else data[:, 0]
    return np.ascontiguousarray(data, dtype=np.float32)


class StreamingResampler:
    """Converts an arbitrary-rate mono stream to 16 kHz.

    Anti-alias low-pass (windowed-sinc FIR, state carried across blocks) followed by
    linear interpolation with a carried fractional position, so block boundaries are seamless.
    """

    def __init__(self, input_rate: float, output_rate: int = TARGET_SAMPLE_RATE, taps: int = 63) -> None:
        self.input_rate = float(input_rate)
        self.output_rate = int(output_rate)
        self.passthrough = abs(self.input_rate - self.output_rate) < 1e-6
        self._step = self.input_rate / self.output_rate
        self._pos = 0.0  # position of the next output sample, relative to self._prev_tail start
        self._tail = np.zeros(0, dtype=np.float32)
        if self.passthrough:
            self._fir = None
            self._history = None
            return
        cutoff = min(0.45 * self.output_rate, 0.45 * self.input_rate) / self.input_rate
        n = np.arange(taps) - (taps - 1) / 2
        h = 2 * cutoff * np.sinc(2 * cutoff * n) * np.hamming(taps)
        self._fir = (h / h.sum()).astype(np.float32)
        self._history = np.zeros(taps - 1, dtype=np.float32)

    def process(self, block: np.ndarray) -> np.ndarray:
        x = np.asarray(block, dtype=np.float32)
        if self.passthrough or x.size == 0:
            return x
        padded = np.concatenate([self._history, x])
        filtered = np.convolve(padded, self._fir, mode="valid").astype(np.float32)
        self._history = padded[-(self._fir.size - 1):]

        data = np.concatenate([self._tail, filtered])
        last = data.size - 1
        if last < 1 or self._pos >= last:
            self._tail = data
            return np.zeros(0, dtype=np.float32)
        positions = np.arange(self._pos, last, self._step)
        out = np.interp(positions, np.arange(data.size), data).astype(np.float32)
        next_pos = self._pos + positions.size * self._step
        keep_from = min(int(math.floor(next_pos)), data.size)
        self._tail = data[keep_from:]
        self._pos = next_pos - keep_from
        return out


class DialogueEnhancer:
    """Streaming port of Strix's ``AudioDSP.enhanceDialogue``.

    1) 1st-order 70 Hz high-pass (state carried across blocks)
    2) soft AGC toward -18 dBFS RMS (0.5x–16x; Strix uses 4x for video), time-smoothed, linearly ramped per block
    3) tanh soft limiter
    Lifts quiet, band-limited phone / ARS audio without boosting silence.
    """

    def __init__(self, sample_rate: int = TARGET_SAMPLE_RATE) -> None:
        rc = 1.0 / (2.0 * math.pi * 70.0)
        dt = 1.0 / sample_rate
        self.alpha = rc / (rc + dt)
        self.sample_rate = sample_rate
        self.target_rms = 0.125
        # Tuned for phone audio (quieter than Strix's video sources): boost down to -60 dBFS, up to 16x.
        self.noise_floor_rms = 0.001
        self.max_gain = 16.0
        self.time_constant = 0.20
        self.reset()

    def reset(self) -> None:
        self._prev_in = 0.0
        self._prev_out = 0.0
        self._gain = 1.0

    def process(self, block: np.ndarray) -> np.ndarray:
        x = np.asarray(block, dtype=np.float32)
        n = x.size
        if n == 0:
            return x
        y = self._highpass(x)

        rms = float(np.sqrt(np.mean(y * y)))
        desired = min(self.max_gain, max(0.5, self.target_rms / rms)) if rms > self.noise_floor_rms else 1.0
        k = 1.0 - math.exp(-(n / self.sample_rate) / self.time_constant)
        start = self._gain
        end = start + (desired - start) * k
        self._gain = end
        y *= np.linspace(start, end, n, dtype=np.float32)
        return np.tanh(y)

    def _highpass(self, x: np.ndarray) -> np.ndarray:
        """y[i] = a*(y[i-1] + x[i] - x[i-1]), vectorized in closed form over short sub-blocks
        (short so a**-n stays well inside float64 range)."""
        a = self.alpha
        out = np.empty(x.size, dtype=np.float32)
        sub = 1024
        for s in range(0, x.size, sub):
            seg = x[s:s + sub].astype(np.float64)
            m = seg.size
            dx = np.empty(m, dtype=np.float64)
            dx[0] = seg[0] - self._prev_in
            dx[1:] = np.diff(seg)
            k = np.arange(1, m + 1, dtype=np.float64)
            pw = a ** k                      # a^(i+1)
            y = pw * (self._prev_out + np.cumsum(dx * a / pw))
            self._prev_in = float(seg[-1])
            self._prev_out = float(y[-1])
            out[s:s + m] = y
        return out
