"""Voice activity detection for offline live captions.

Silero VAD (MIT, https://github.com/snakers4/silero-vad) runs on ONNX Runtime and gives a
speech probability for every 32 ms window. SpeechSegmenter turns those probabilities into
utterances: it starts a segment when speech begins, keeps a short pre-roll so the first
syllable is not clipped, and closes the segment after a pause (or when it gets too long).

SpeechSegmenter is pure logic with no model, so it is unit-tested with synthetic probabilities.
"""

from __future__ import annotations

from collections import deque
from pathlib import Path

import numpy as np

SAMPLE_RATE = 16_000
WINDOW_SIZE = 512  # samples per Silero window at 16 kHz (32 ms)


class SileroVad:
    """Streaming Silero VAD (v5/v6 ONNX graph). Keeps the LSTM state between windows."""

    CONTEXT_SIZE = 64

    def __init__(self, model_path: str | Path, num_threads: int = 1) -> None:
        import onnxruntime

        opts = onnxruntime.SessionOptions()
        opts.inter_op_num_threads = 1
        opts.intra_op_num_threads = max(1, int(num_threads))
        opts.log_severity_level = 3
        self._session = onnxruntime.InferenceSession(
            str(model_path), sess_options=opts, providers=["CPUExecutionProvider"]
        )
        self._sr = np.array(SAMPLE_RATE, dtype=np.int64)
        self.reset()

    def reset(self) -> None:
        self._state = np.zeros((2, 1, 128), dtype=np.float32)
        self._context = np.zeros((1, self.CONTEXT_SIZE), dtype=np.float32)

    def probability(self, window: np.ndarray) -> float:
        """Speech probability (0..1) for exactly WINDOW_SIZE samples of 16 kHz mono audio."""
        x = np.asarray(window, dtype=np.float32).reshape(1, WINDOW_SIZE)
        inp = np.concatenate([self._context, x], axis=1)
        out, state = self._session.run(None, {"input": inp, "state": self._state, "sr": self._sr})
        self._state = state
        self._context = inp[:, -self.CONTEXT_SIZE:]
        return float(np.asarray(out).reshape(-1)[0])


class SpeechSegmenter:
    """Turns per-window speech probabilities into speech segments (all sizes in seconds)."""

    def __init__(
        self,
        *,
        threshold: float = 0.45,
        min_silence: float = 0.45,
        min_speech: float = 0.25,
        max_speech: float = 12.0,
        pad: float = 0.1,
        window_size: int = WINDOW_SIZE,
        sample_rate: int = SAMPLE_RATE,
    ) -> None:
        win_s = window_size / sample_rate
        self.threshold = threshold
        self.neg_threshold = max(threshold - 0.15, 0.01)
        self.min_silence_windows = max(1, round(min_silence / win_s))
        self.min_speech_windows = max(1, round(min_speech / win_s))
        self.max_speech_windows = max(2, round(max_speech / win_s))
        self.pad_windows = max(0, round(pad / win_s))
        self.window_size = window_size
        self.reset()

    def reset(self) -> None:
        self._pre_roll: deque[np.ndarray] = deque(maxlen=max(1, self.pad_windows))
        self._current: list[np.ndarray] = []
        self._triggered = False
        self._speech_windows = 0
        self._silence_windows = 0  # windows since speech dropped below neg_threshold

    @property
    def is_speech(self) -> bool:
        return self._triggered

    def current_segment(self) -> np.ndarray | None:
        """Audio of the utterance in progress (pre-roll included), or None between utterances."""
        if not self._triggered or not self._current:
            return None
        return np.concatenate(self._current)

    def accept(self, window: np.ndarray, prob: float) -> list[np.ndarray]:
        """Feed one window and its speech probability. Returns any segments that just ended."""
        done: list[np.ndarray] = []
        if not self._triggered:
            if prob >= self.threshold:
                self._triggered = True
                self._current = list(self._pre_roll) if self.pad_windows else []
                self._pre_roll.clear()
                self._current.append(window)
                self._speech_windows = 1
                self._silence_windows = 0
            elif self.pad_windows:
                self._pre_roll.append(window)
            return done

        self._current.append(window)
        if prob >= self.threshold:
            self._speech_windows += 1
            self._silence_windows = 0
        elif prob < self.neg_threshold or self._silence_windows > 0:
            self._silence_windows += 1

        if self._silence_windows >= self.min_silence_windows:
            seg = self._close(trailing_silence=self._silence_windows)
            if seg is not None:
                done.append(seg)
        elif len(self._current) >= self.max_speech_windows:
            # Long uninterrupted speech (ARS prompts): cut here and keep listening.
            done.append(np.concatenate(self._current))
            self._current = []
            self._speech_windows = 0
            self._silence_windows = 0
        return done

    def flush(self) -> list[np.ndarray]:
        """Close the utterance in progress (used when captions stop)."""
        if not self._triggered:
            return []
        seg = self._close(trailing_silence=self._silence_windows)
        return [seg] if seg is not None else []

    def _close(self, trailing_silence: int) -> np.ndarray | None:
        keep = len(self._current) - max(0, trailing_silence - self.pad_windows)
        windows = self._current[:max(0, keep)]
        tail = self._current[-self.pad_windows:] if self.pad_windows else []
        long_enough = self._speech_windows >= self.min_speech_windows
        self._triggered = False
        self._current = []
        self._speech_windows = 0
        self._silence_windows = 0
        self._pre_roll.clear()
        for w in tail:
            self._pre_roll.append(w)
        if not long_enough or not windows:
            return None
        return np.concatenate(windows)


class StreamingVad:
    """Silero VAD + SpeechSegmenter over an arbitrary-size stream of 16 kHz mono samples."""

    def __init__(self, model_path: str | Path, **segmenter_options: float) -> None:
        self.model = SileroVad(model_path)
        self.segmenter = SpeechSegmenter(**segmenter_options)
        self._pending = np.zeros(0, dtype=np.float32)

    def accept_waveform(self, samples: np.ndarray) -> list[np.ndarray]:
        pending = np.concatenate([self._pending, np.asarray(samples, dtype=np.float32)])
        segments: list[np.ndarray] = []
        offset = 0
        while pending.size - offset >= WINDOW_SIZE:
            window = pending[offset:offset + WINDOW_SIZE]
            segments.extend(self.segmenter.accept(window, self.model.probability(window)))
            offset += WINDOW_SIZE
        self._pending = pending[offset:].copy()
        return segments

    def is_speech_detected(self) -> bool:
        return self.segmenter.is_speech

    def current_segment(self) -> np.ndarray | None:
        return self.segmenter.current_segment()

    def flush(self) -> list[np.ndarray]:
        segments = self.segmenter.flush()
        self.reset()
        return segments

    def reset(self) -> None:
        self.model.reset()
        self.segmenter.reset()
        self._pending = np.zeros(0, dtype=np.float32)
