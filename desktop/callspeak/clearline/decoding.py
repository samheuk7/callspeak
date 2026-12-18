"""Transcription of one speech segment: mel -> encoder -> token decoding with fallback.

The decoding rules follow whisper.cpp's whisper_full() in single-segment, no-timestamp mode
(the mode CallSpeak uses): greedy decoding at temperature 0; if the result looks unreliable
(average log-probability below -1, or a repetition loop), retry with sampling at rising
temperatures and keep the best of several candidates; report silence when the model's
no-speech probability is high and its confidence low.

The lighter part is the audio window. whisper.cpp encodes 30 s for every final result; here
`audio_window_frames()` sizes the encoder to the speech plus a margin, for partial and final
results alike. Whisper was trained on 30 s windows, so `full_window=True` keeps the original
behaviour for anyone who wants to compare accuracy.
"""

from __future__ import annotations

from dataclasses import dataclass, field
import math
from pathlib import Path
import threading
import time

import numpy as np

from .audio import SAMPLE_RATE, log_mel_spectrogram
from .ggml_file import load_ggml_whisper
from .model import WhisperModel
from .tokenizer import WhisperTokenizer


def audio_window_frames(num_samples: int, n_audio_ctx: int = 1500, margin_frames: int = 128) -> int:
    """Encoder positions for a clip: 50 per second of audio plus a margin, rounded up to a
    multiple of 16 (fewer distinct shapes), at most the model's 30 s."""
    frames = math.ceil(num_samples / SAMPLE_RATE * 50.0) + margin_frames
    frames = (frames + 15) // 16 * 16
    return max(64, min(n_audio_ctx, frames))


@dataclass
class DecodeOptions:
    language: str = "ko"
    temperatures: tuple[float, ...] = (0.0, 0.2, 0.4, 0.6, 0.8, 1.0)
    best_of: int = 5
    logprob_threshold: float = -1.0
    entropy_threshold: float = 2.4
    no_speech_threshold: float = 0.6
    suppress_blank: bool = True
    suppress_non_speech: bool = True
    full_window: bool = False  # encode 30 s like whisper.cpp instead of just the speech
    window_margin_frames: int = 128
    max_tokens: int | None = None  # end a segment after this many tokens (whisper.cpp max_tokens)
    seed: int | None = 0


@dataclass
class DecodeResult:
    text: str
    tokens: list[int]
    avg_logprob: float
    no_speech_prob: float
    temperature: float
    audio_ctx: int
    timings: dict[str, float] = field(default_factory=dict)


@dataclass
class _Candidate:
    tokens: list[int]
    logprobs: list[float]
    completed: bool = False
    failed: bool = False

    def score(self) -> tuple[float, float]:
        n = len(self.tokens)
        if n == 0:
            return -math.inf, 0.0
        total = float(sum(self.logprobs))
        tail = self.tokens[-32:]
        counts: dict[int, int] = {}
        for t in tail:
            counts[t] = counts.get(t, 0) + 1
        entropy = -sum(c / len(tail) * math.log(c / len(tail)) for c in counts.values())
        return total / n, entropy


def _log_softmax(x: np.ndarray) -> np.ndarray:
    m = x.max(axis=-1, keepdims=True)
    z = x - m
    return z - np.log(np.exp(z).sum(axis=-1, keepdims=True))


class QuickClearline:
    """Loads a whisper.cpp ggml model file and transcribes 16 kHz mono speech segments.
    Not thread-safe; use one instance per worker thread."""

    def __init__(self, model_path: str | Path, options: DecodeOptions | None = None) -> None:
        f = load_ggml_whisper(model_path)
        self.model = WhisperModel(f)
        self.tokenizer = WhisperTokenizer(f.vocab, f.hparams.n_vocab)
        self.options = options or DecodeOptions()
        self.model_path = Path(model_path)
        self._space = self.tokenizer.token_id(" ")
        self._suppress_cache: dict[bool, np.ndarray] = {}
        self._lock = threading.Lock()

    @property
    def hparams(self):
        return self.model.hparams

    def _suppressed(self, non_speech: bool) -> np.ndarray:
        if non_speech not in self._suppress_cache:
            self._suppress_cache[non_speech] = np.array(self.tokenizer.suppressed_ids(non_speech), dtype=np.int64)
        return self._suppress_cache[non_speech]

    # ------------------------------------------------------------ public

    def window_for(self, num_samples: int, options: DecodeOptions | None = None) -> int:
        o = options or self.options
        if o.full_window:
            return self.hparams.n_audio_ctx
        return audio_window_frames(num_samples, self.hparams.n_audio_ctx, o.window_margin_frames)

    def encode(self, samples: np.ndarray, audio_ctx: int) -> np.ndarray:
        mel = log_mel_spectrogram(samples, self.model.mel_filters, n_frames=2 * audio_ctx)
        return self.model.encode(mel)

    def transcribe(self, samples: np.ndarray, options: DecodeOptions | None = None,
                   audio_ctx: int | None = None) -> DecodeResult:
        o = options or self.options
        samples = np.asarray(samples, dtype=np.float32).reshape(-1)
        n_ctx = audio_ctx or self.window_for(samples.size, o)
        timings: dict[str, float] = {}
        with self._lock:
            t0 = time.perf_counter()
            if samples.size < SAMPLE_RATE // 10:  # whisper.cpp ignores < 100 ms
                return DecodeResult("", [], 0.0, 1.0, 0.0, n_ctx, timings)
            audio = self.encode(samples, n_ctx)
            cross = self.model.cross_cache(audio)
            timings["encode_s"] = time.perf_counter() - t0
            t1 = time.perf_counter()
            result = self._decode_with_fallback(cross, o)
            timings["decode_s"] = time.perf_counter() - t1
        result.audio_ctx = n_ctx
        result.timings = timings
        return result

    # ------------------------------------------------------------ decoding

    def _decode_with_fallback(self, cross, o: DecodeOptions) -> DecodeResult:
        tok = self.tokenizer
        prompt = tok.prompt(o.language)
        rng = np.random.default_rng(o.seed)
        no_speech_prob = 0.0
        best: _Candidate | None = None
        best_avg = -math.inf
        used_t = 0.0
        temps = o.temperatures or (0.0,)
        for it, t in enumerate(temps):
            n_dec = 1 if t <= 0.0 else max(1, o.best_of)
            state = self.model.new_state(cross, batch=1)
            first = self.model.decode(np.array([prompt]), state)  # (1, V)
            if it == 0:
                probs = np.exp(_log_softmax(first[0].astype(np.float64)))
                no_speech_prob = float(probs[tok.nosp])
            if n_dec > 1:
                state.select(np.zeros(n_dec, dtype=np.int64))
                first = np.repeat(first, n_dec, axis=0)
            cands = self._run(state, first, n_dec, t, o, rng)

            best, best_avg = None, -math.inf
            for c in cands:
                if c.failed:
                    continue
                avg, entropy = c.score()
                if len(c.tokens) > 32 and entropy < o.entropy_threshold:
                    c.failed = True
                    continue
                if avg > best_avg:
                    best, best_avg = c, avg
            used_t = t
            if it == len(temps) - 1:
                break
            if best is not None and not (best_avg < o.logprob_threshold and no_speech_prob < o.no_speech_threshold):
                break

        if best is None:
            # every candidate failed even at the last temperature: keep the greedy-style text-free result
            return DecodeResult("", [], -math.inf, no_speech_prob, used_t, 0)
        if no_speech_prob > o.no_speech_threshold and best_avg < o.logprob_threshold:
            return DecodeResult("", best.tokens, best_avg, no_speech_prob, used_t, 0)
        return DecodeResult(tok.decode(best.tokens).strip(), best.tokens, best_avg, no_speech_prob, used_t, 0)

    def _run(self, state, logits: np.ndarray, n_dec: int, temperature: float,
             o: DecodeOptions, rng: np.random.Generator) -> list[_Candidate]:
        tok = self.tokenizer
        suppressed = self._suppressed(o.suppress_non_speech)
        n_max = self.hparams.n_text_ctx // 2 - 4
        cands = [_Candidate([], []) for _ in range(n_dec)]
        for i in range(n_max):
            x = logits.astype(np.float64)
            if temperature > 0.0:
                x = x / temperature
            x[:, suppressed] = -np.inf
            if i == 0 and o.suppress_blank:
                x[:, tok.eot] = -np.inf
                if self._space is not None:
                    x[:, self._space] = -np.inf
            logp = _log_softmax(x)
            if temperature > 0.0:
                p = np.exp(logp)
                p /= p.sum(axis=1, keepdims=True)
                chosen = np.array([rng.choice(p.shape[1], p=row) for row in p])
            else:
                chosen = x.argmax(axis=1)

            for j, c in enumerate(cands):
                if c.completed or c.failed:
                    continue
                tid = int(chosen[j])
                c.tokens.append(tid)
                c.logprobs.append(float(logp[j, tid]))
                if tid == tok.eot or (o.max_tokens is not None and len(c.tokens) > o.max_tokens):
                    c.completed = True  # whisper.cpp also ends a segment at max_tokens
            if all(c.completed or c.failed for c in cands):
                break
            feed = np.array([[c.tokens[-1]] for c in cands], dtype=np.int64)
            logits = self.model.decode(feed, state)
        for c in cands:
            if not c.completed:
                c.failed = True  # stuck in a repetition loop
        return cands
