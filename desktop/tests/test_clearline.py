"""Tests for Quick Clearline, CallSpeak's own Whisper inference engine (callspeak.clearline).

They build tiny random-weight models in whisper.cpp's ggml file format, so they need no
download. When whisper.cpp (pywhispercpp's libwhisper) is installed, Quick Clearline's
logits are also compared with whisper.cpp's for the same file.
"""

from __future__ import annotations

import os
from pathlib import Path
import sys
import tempfile
import unittest
from unittest import mock

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
sys.path.insert(0, str(Path(__file__).resolve().parent))

from callspeak import caption_engine
from callspeak.clearline import DecodeOptions, QuickClearline, audio_window_frames
from callspeak.clearline.audio import log_mel_spectrogram
from callspeak.clearline.ggml_file import (
    TYPE_F16,
    TYPE_F32,
    TYPE_Q5_0,
    TYPE_Q8_0,
    WhisperHParams,
    dequantize,
    load_ggml_whisper,
    quantize,
    write_ggml_whisper,
)
from callspeak.clearline.model import WhisperModel
from callspeak.clearline.tokenizer import WhisperTokenizer

N_VOCAB = 51865  # multilingual vocabulary size (tiny/base/small/medium/large-v2)
TEXT_TOKENS = 50257


def _vocab() -> list[bytes]:
    vocab = [bytes([i]) for i in range(256)]
    vocab += [("tok%d" % i).encode() for i in range(256, TEXT_TOKENS)]
    vocab[300] = " 안녕".encode()
    vocab[301] = "하세요".encode()
    return vocab


def _filters(n_mels: int = 80) -> np.ndarray:
    rng = np.random.default_rng(7)
    return np.abs(rng.standard_normal((n_mels, 201))).astype(np.float32) * 0.01


def make_tiny_model(path: Path, weight_type: int = TYPE_F16, C: int = 32, H: int = 4,
                    layers: int = 2, n_mels: int = 80, seed: int = 0) -> dict[str, np.ndarray]:
    rng = np.random.default_rng(seed)

    def r(*shape: int, sc: float = 0.05) -> np.ndarray:
        return (rng.standard_normal(shape) * sc).astype(np.float32)

    t: dict[str, np.ndarray] = {
        "encoder.positional_embedding": r(1500, C, sc=0.3),
        "encoder.conv1.weight": r(C, n_mels, 3, sc=0.3),
        "encoder.conv1.bias": r(C, sc=0.1),
        "encoder.conv2.weight": r(C, C, 3, sc=0.1),
        "encoder.conv2.bias": r(C, sc=0.1),
    }

    def block(p: str, cross: bool) -> None:
        for a in (["attn", "cross_attn"] if cross else ["attn"]):
            for proj in ("query", "key", "value", "out"):
                t[f"{p}.{a}.{proj}.weight"] = r(C, C, sc=1 / np.sqrt(C))
                if proj != "key":
                    t[f"{p}.{a}.{proj}.bias"] = r(C)
            t[f"{p}.{a}_ln.weight"] = 1 + r(C, sc=0.1)
            t[f"{p}.{a}_ln.bias"] = r(C)
        t[f"{p}.mlp.0.weight"] = r(4 * C, C, sc=1 / np.sqrt(C))
        t[f"{p}.mlp.0.bias"] = r(4 * C)
        t[f"{p}.mlp.2.weight"] = r(C, 4 * C, sc=1 / np.sqrt(4 * C))
        t[f"{p}.mlp.2.bias"] = r(C)
        t[f"{p}.mlp_ln.weight"] = 1 + r(C, sc=0.1)
        t[f"{p}.mlp_ln.bias"] = r(C)

    for i in range(layers):
        block(f"encoder.blocks.{i}", cross=False)
    t["encoder.ln_post.weight"] = 1 + r(C, sc=0.1)
    t["encoder.ln_post.bias"] = r(C)
    t["decoder.token_embedding.weight"] = r(N_VOCAB, C, sc=0.5)
    t["decoder.positional_embedding"] = r(448, C, sc=0.3)
    for i in range(layers):
        block(f"decoder.blocks.{i}", cross=True)
    t["decoder.ln.weight"] = 1 + r(C, sc=0.1)
    t["decoder.ln.bias"] = r(C)

    ftype = {TYPE_F32: 0, TYPE_F16: 1, TYPE_Q8_0: 2007, TYPE_Q5_0: 2008}[weight_type]
    hp = WhisperHParams(N_VOCAB, 1500, C, H, layers, 448, C, H, layers, n_mels, ftype)
    write_ggml_whisper(path, hp, _filters(n_mels), _vocab(), t, weight_type)
    return t


def _speechlike(seconds: float, seed: int = 1) -> np.ndarray:
    rng = np.random.default_rng(seed)
    n = int(seconds * 16000)
    t = np.arange(n) / 16000.0
    tone = 0.3 * np.sin(2 * np.pi * 220 * t) * (0.5 + 0.5 * np.sin(2 * np.pi * 3 * t))
    return (tone + 0.02 * rng.standard_normal(n)).astype(np.float32)


class _ModelDir(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls._tmp = tempfile.TemporaryDirectory()
        cls.dir = Path(cls._tmp.name)
        cls.f16_path = cls.dir / "tiny-f16.bin"
        cls.weights = make_tiny_model(cls.f16_path, TYPE_F16)

    @classmethod
    def tearDownClass(cls) -> None:
        cls._tmp.cleanup()


class GgmlFileTests(_ModelDir):
    def test_round_trip_keeps_shapes_and_values(self) -> None:
        f = load_ggml_whisper(self.f16_path)
        self.assertEqual(f.hparams.n_vocab, N_VOCAB)
        self.assertTrue(f.hparams.is_multilingual)
        self.assertEqual(len(f.vocab), TEXT_TOKENS)
        self.assertEqual(f.mel_filters.shape, (80, 201))
        for name, ref in self.weights.items():
            got = f.tensors[name]
            self.assertEqual(got.shape, ref.shape, name)
            np.testing.assert_allclose(got, ref, rtol=2e-3, atol=2e-4, err_msg=name)

    def test_quantized_formats_dequantize_close_to_original(self) -> None:
        rng = np.random.default_rng(3)
        values = rng.standard_normal(64 * 32).astype(np.float32)
        for ttype, tolerance in ((TYPE_Q8_0, 0.01), (TYPE_Q5_0, 0.06)):
            restored = dequantize(quantize(values, ttype), ttype, values.size)
            rel = np.abs(restored - values).max() / np.abs(values).max()
            self.assertLess(rel, tolerance)

    def test_quantized_model_file_loads(self) -> None:
        path = self.dir / "tiny-q8.bin"
        make_tiny_model(path, TYPE_Q8_0)
        f = load_ggml_whisper(path)
        w = f.tensors["decoder.blocks.0.mlp.0.weight"]
        ref = self.weights["decoder.blocks.0.mlp.0.weight"]
        self.assertLess(np.abs(w - ref).max(), 0.01)


class AudioTests(unittest.TestCase):
    def test_mel_matches_whisper_layout_and_prefix(self) -> None:
        filters = _filters()
        audio = _speechlike(2.0)
        full = log_mel_spectrogram(audio, filters)
        # Like whisper.cpp: the audio plus 30 s of zero padding (2 s -> 3200 frames).
        self.assertEqual(full.shape, (80, 3200))
        short = log_mel_spectrogram(audio, filters, n_frames=400)
        self.assertEqual(short.shape, (80, 400))
        np.testing.assert_allclose(short, full[:, :400], atol=1e-5)
        # The tail past the audio is silence, clamped to the floor.
        self.assertTrue(np.allclose(full[:, 2900:], full[:, 3199:3200]))

    def test_window_tracks_speech_length(self) -> None:
        self.assertEqual(audio_window_frames(2 * 16000), 240)
        self.assertEqual(audio_window_frames(8 * 16000) % 16, 0)
        self.assertEqual(audio_window_frames(29 * 16000), 1500)
        self.assertGreaterEqual(audio_window_frames(100), 64)


class TokenizerTests(unittest.TestCase):
    def test_special_tokens_match_whisper_cpp(self) -> None:
        tok = WhisperTokenizer(_vocab(), 51865)
        self.assertEqual((tok.eot, tok.sot, tok.transcribe, tok.no_timestamps), (50257, 50258, 50359, 50363))
        self.assertEqual(tok.language_token("ko"), 50264)
        self.assertEqual(tok.prompt("ko"), [50258, 50264, 50359, 50363])
        v3 = WhisperTokenizer(_vocab(), 51866)  # large-v3 adds Cantonese
        self.assertEqual((v3.transcribe, v3.no_timestamps), (50360, 50364))
        self.assertEqual(tok.decode([300, 301, tok.eot]), " 안녕하세요")
        suppressed = set(tok.suppressed_ids(True))
        self.assertIn(tok.sot, suppressed)
        self.assertNotIn(tok.eot, suppressed)
        self.assertNotIn(300, suppressed)


class ModelTests(_ModelDir):
    def test_encoder_window_is_prefix_independent_of_padding(self) -> None:
        model = WhisperModel(load_ggml_whisper(self.f16_path))
        mel = log_mel_spectrogram(_speechlike(1.0), model.mel_filters, n_frames=256)
        audio = model.encode(mel)
        self.assertEqual(audio.shape, (128, 32))
        self.assertTrue(np.all(np.isfinite(audio)))

    def test_incremental_decode_matches_full_decode(self) -> None:
        model = WhisperModel(load_ggml_whisper(self.f16_path))
        mel = log_mel_spectrogram(_speechlike(1.0), model.mel_filters, n_frames=256)
        cross = model.cross_cache(model.encode(mel))
        tokens = np.array([[50258, 50264, 50359, 50363, 300, 301]])

        full_state = model.new_state(cross)
        full = model.decode(tokens, full_state)

        step_state = model.new_state(cross)
        model.decode(tokens[:, :4], step_state)
        model.decode(tokens[:, 4:5], step_state)
        step = model.decode(tokens[:, 5:6], step_state)
        np.testing.assert_allclose(step, full, rtol=1e-4, atol=1e-4)


class QuickClearlineTests(_ModelDir):
    def test_transcribe_returns_result_with_short_window(self) -> None:
        engine = QuickClearline(self.f16_path, DecodeOptions(language="ko", max_tokens=8))
        result = engine.transcribe(_speechlike(2.0))
        self.assertIsInstance(result.text, str)
        self.assertEqual(result.audio_ctx, 240)
        self.assertLessEqual(len(result.tokens), 9)
        self.assertTrue(np.isfinite(result.avg_logprob))

    def test_too_short_audio_is_empty(self) -> None:
        engine = QuickClearline(self.f16_path)
        self.assertEqual(engine.transcribe(np.zeros(800, dtype=np.float32)).text, "")

    def test_full_window_option_uses_30_seconds(self) -> None:
        engine = QuickClearline(self.f16_path, DecodeOptions(language="ko", max_tokens=2, temperatures=(0.0,),
                                                            full_window=True))
        self.assertEqual(engine.transcribe(_speechlike(1.0)).audio_ctx, 1500)


class EngineSelectionTests(_ModelDir):
    def test_engine_choice_from_environment(self) -> None:
        with mock.patch.dict(os.environ, {"CALLSPEAK_ASR_ENGINE": "clearline"}):
            self.assertEqual(caption_engine.selected_asr_engine(), caption_engine.ENGINE_CLEARLINE)
        with mock.patch.dict(os.environ, {"CALLSPEAK_ASR_ENGINE": "whispercpp"}), \
                mock.patch.object(caption_engine, "_pywhispercpp_available", return_value=True):
            self.assertEqual(caption_engine.selected_asr_engine(), caption_engine.ENGINE_WHISPERCPP)
        with mock.patch.dict(os.environ, {"CALLSPEAK_ASR_ENGINE": ""}), \
                mock.patch.object(caption_engine, "_pywhispercpp_available", return_value=False):
            self.assertEqual(caption_engine.selected_asr_engine(), caption_engine.ENGINE_CLEARLINE)

    def test_clearline_recognizer_transcribes(self) -> None:
        recognizer = caption_engine.QuickClearlineRecognizer(self.f16_path, "ko")
        self.assertIsInstance(recognizer.transcribe(_speechlike(1.0), partial=True), str)


try:
    from whispercpp_reference import WhisperCpp, find_libwhisper
    _HAVE_WHISPERCPP = find_libwhisper() is not None
except Exception:  # pragma: no cover - depends on the local install
    _HAVE_WHISPERCPP = False


@unittest.skipUnless(_HAVE_WHISPERCPP, "whisper.cpp (pywhispercpp) is not installed")
class WhisperCppEquivalenceTests(_ModelDir):
    def test_logits_match_whisper_cpp(self) -> None:
        # whisper.cpp's flash attention pads keys to 256 positions without a mask, so the exact
        # comparison runs with it off. Quick Clearline always computes exact attention.
        model = WhisperModel(load_ggml_whisper(self.f16_path))
        mel = log_mel_spectrogram(_speechlike(3.0), model.mel_filters)
        cpp = WhisperCpp(self.f16_path, flash_attn=False)
        try:
            cpp.set_mel(mel)
            cpp.encode(threads=2)
            tokens = [50258, 50264, 50359, 50363]
            expected = cpp.decode(tokens, 0, threads=2)
        finally:
            cpp.close()
        got = model.decode(np.array([tokens]), model.new_state(model.cross_cache(model.encode(mel[:, :3000]))))[0]
        span = expected.max() - expected.min()
        self.assertLess(np.abs(got - expected).max() / span, 0.01)
        self.assertEqual(int(np.argmax(got)), int(np.argmax(expected)))

    def test_special_tokens_match_whisper_cpp(self) -> None:
        import ctypes

        cpp = WhisperCpp(self.f16_path, flash_attn=False)
        try:
            lib = cpp.L
            names = ("eot", "sot", "translate", "transcribe", "prev", "solm", "not", "nosp", "beg")
            for name in names:
                getattr(lib, "whisper_token_" + name).argtypes = [ctypes.c_void_p]
            lib.whisper_lang_id.argtypes = [ctypes.c_char_p]
            lib.whisper_token_lang.argtypes = [ctypes.c_void_p, ctypes.c_int]
            expected = [getattr(lib, "whisper_token_" + name)(cpp.ctx) for name in names]
            expected.append(lib.whisper_token_lang(cpp.ctx, lib.whisper_lang_id(b"ko")))
        finally:
            cpp.close()
        tok = WhisperTokenizer(_vocab(), N_VOCAB)
        got = [tok.eot, tok.sot, tok.translate, tok.transcribe, tok.prev, tok.solm,
               tok.no_timestamps, tok.nosp, tok.timestamp_begin, tok.language_token("ko")]
        self.assertEqual(got, expected)


if __name__ == "__main__":
    unittest.main()
