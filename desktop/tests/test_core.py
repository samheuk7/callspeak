from __future__ import annotations

import os
from pathlib import Path
import sys
import tempfile
import unittest
import wave

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from callspeak.audio_devices import is_virtual_device_name
from callspeak.audio_router import StereoRingBuffer
from callspeak.chunker import TextChunker
from callspeak.feedback_guard import FeedbackGuard
from callspeak.models import AppSettings, AudioDeviceInfo, OutputMode, QuickPhrase
from callspeak.settings_store import SettingsStore
from callspeak.transcript import CAPTION_LABEL, TranscriptEntry, default_transcript_filename, format_transcript_text
from callspeak.dsp import DialogueEnhancer, StreamingResampler
from callspeak import stt_models
from callspeak.caption_engine import CaptionEngine, clean_whisper_text, partial_audio_context
from callspeak.vad import SpeechSegmenter
import numpy as np


class CallSpeakCrossPlatformCoreTests(unittest.TestCase):
    def test_text_chunker_rejects_empty_and_splits_korean_english(self) -> None:
        self.assertEqual(TextChunker.split("   \n\t "), [])
        long_text = (
            "안녕하세요. CallSpeak 윈도우와 리눅스, 맥 범용 통화 음성 읽기 테스트입니다. "
            "긴 문장을 입력했을 때도 자연스럽게 문장 경계에서 분할되어 멈춤 없이 재생되어야 합니다. "
            "This is an English paragraph verifying clean cross-platform sentence splitting for responsive offline speech playback!"
        )
        chunks = TextChunker.split(long_text, max_chars=95)
        self.assertGreaterEqual(len(chunks), 3)
        for chunk in chunks:
            self.assertTrue(chunk)
            self.assertLessEqual(len(chunk), 100)

    def test_virtual_device_detection_all_platforms(self) -> None:
        self.assertTrue(is_virtual_device_name("BlackHole 2ch"))
        self.assertTrue(is_virtual_device_name("CABLE Input (VB-Audio Virtual Cable)"))
        self.assertTrue(is_virtual_device_name("CallSpeak_Virtual_Output"))
        self.assertFalse(is_virtual_device_name("MacBook Pro Speakers"))
        self.assertFalse(is_virtual_device_name("Realtek High Definition Audio"))

    def test_feedback_guard_blocks_virtual_mic_loop(self) -> None:
        vbcable = AudioDeviceInfo(
            index=10,
            name="CABLE Input (VB-Audio Virtual Cable)",
            hostapi="WASAPI",
            max_input_channels=2,
            max_output_channels=2,
            default_samplerate=48000.0,
            is_virtual=True,
        )
        speakers = AudioDeviceInfo(
            index=1,
            name="Realtek Speakers",
            hostapi="WASAPI",
            max_input_channels=0,
            max_output_channels=2,
            default_samplerate=48000.0,
            is_virtual=False,
            is_default_output=True,
        )
        res = FeedbackGuard.validate(
            mode=OutputMode.CALL_MIXED_WITH_MIC,
            virtual_output=vbcable,
            monitor_output=speakers,
            microphone_input=vbcable,
            enable_monitoring=True,
        )
        self.assertTrue(res.is_blocked)
        self.assertIsNotNone(res.blocking_reason)

    def test_feedback_guard_warns_when_virtual_is_default_output(self) -> None:
        vbcable = AudioDeviceInfo(
            index=10,
            name="CABLE Input (VB-Audio Virtual Cable)",
            hostapi="WASAPI",
            max_input_channels=2,
            max_output_channels=2,
            default_samplerate=48000.0,
            is_virtual=True,
            is_default_output=True,
        )
        speakers = AudioDeviceInfo(
            index=1,
            name="Headphones",
            hostapi="WASAPI",
            max_input_channels=0,
            max_output_channels=2,
            default_samplerate=48000.0,
            is_virtual=False,
        )
        res = FeedbackGuard.validate(
            mode=OutputMode.CALL_TTS_ONLY,
            virtual_output=vbcable,
            monitor_output=speakers,
            microphone_input=None,
            enable_monitoring=True,
        )
        self.assertFalse(res.is_blocked)
        self.assertTrue(any("루프 주의" in w for w in res.warnings))

    def test_stereo_ring_buffer_preserves_samples_and_pads_silence(self) -> None:
        ring = StereoRingBuffer(capacity_frames=4096)
        ring.write([0.25, 0.5, -0.5, 0.75], [-0.25, 0.1, 0.2, -0.75])
        out_l, out_r = ring.read(6)
        self.assertEqual(out_l[:4], [0.25, 0.5, -0.5, 0.75])
        self.assertEqual(out_r[:4], [-0.25, 0.1, 0.2, -0.75])
        self.assertEqual(out_l[4:], [0.0, 0.0])
        self.assertEqual(out_r[4:], [0.0, 0.0])

    def test_settings_store_persists_settings_and_quick_phrases_only(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            store = SettingsStore(config_dir=Path(tmp))
            settings = AppSettings(
                output_mode=OutputMode.CALL_TTS_ONLY,
                rate_multiplier=1.15,
                tts_volume=0.75,
                virtual_output_device_name="CallSpeak_Virtual_Output",
            )
            store.save_settings(settings)
            loaded = store.load_settings()
            self.assertEqual(loaded.output_mode, OutputMode.CALL_TTS_ONLY)
            self.assertAlmostEqual(loaded.rate_multiplier, 1.15, places=3)
            self.assertEqual(loaded.virtual_output_device_name, "CallSpeak_Virtual_Output")

            phrase = QuickPhrase(title="인사", text="안녕하세요, 잠시만 기다려 주세요.", shortcut_slot=1)
            store.save_quick_phrases([phrase])
            loaded_phrases = store.load_quick_phrases()
            self.assertEqual(len(loaded_phrases), 1)
            self.assertEqual(loaded_phrases[0].title, "인사")

    def test_transcript_formatting_and_default_filename(self) -> None:
        entries = [
            TranscriptEntry(text="안녕하세요. 통화 테스트입니다.", output_mode=OutputMode.CALL_TTS_ONLY),
            TranscriptEntry(text="잠시만 기다려 주세요.", output_mode=OutputMode.CALL_TTS_ONLY),
        ]
        rendered = format_transcript_text(entries)
        self.assertIn("CallSpeak 통화 발화 기록", rendered)
        self.assertIn("총 발화 수: 2건", rendered)
        self.assertIn("안녕하세요. 통화 테스트입니다.", rendered)
        self.assertIn("잠시만 기다려 주세요.", rendered)
        fname = default_transcript_filename()
        self.assertTrue(fname.startswith("CallSpeak_통화기록_") and fname.endswith(".txt"))


class LiveCaptionCoreTests(unittest.TestCase):
    def test_streaming_resampler_48k_to_16k_is_seamless(self) -> None:
        rate = 48_000
        t = np.arange(rate * 2) / rate
        tone = np.sin(2 * np.pi * 440 * t).astype(np.float32)
        rs = StreamingResampler(rate)
        out = np.concatenate([rs.process(tone[i:i + 1234]) for i in range(0, tone.size, 1234)])
        self.assertAlmostEqual(out.size, 32_000, delta=4)
        # No discontinuities at block boundaries: a clean 440 Hz tone never jumps more than ~0.2 per sample at 16 kHz.
        self.assertLess(float(np.max(np.abs(np.diff(out[100:])))), 0.2)

    def test_resampler_passthrough_at_16k(self) -> None:
        x = np.random.default_rng(1).normal(0, 0.1, 1000).astype(np.float32)
        self.assertTrue(np.array_equal(StreamingResampler(16_000).process(x), x))

    def test_dialogue_enhancer_boosts_quiet_speech_but_not_silence(self) -> None:
        enh = DialogueEnhancer()
        t = np.arange(16_000) / 16_000
        quiet = (0.01 * np.sin(2 * np.pi * 300 * t)).astype(np.float32)
        out = np.concatenate([enh.process(quiet[i:i + 800]) for i in range(0, quiet.size, 800)])
        self.assertGreater(float(np.sqrt(np.mean(out[-4000:] ** 2))), 0.05)
        self.assertLessEqual(float(np.max(np.abs(out))), 1.0)
        enh.reset()
        silence = np.zeros(1600, dtype=np.float32)
        self.assertEqual(float(np.max(np.abs(enh.process(silence)))), 0.0)

    def test_caption_models_found_via_env_dir(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / "whisper").mkdir()
            for f in ("whisper/ggml-base.bin", "whisper/ggml-small.bin", "silero_vad.onnx"):
                (root / f).write_bytes(b"x")
            old = os.environ.get("CALLSPEAK_MODELS_DIR")
            os.environ["CALLSPEAK_MODELS_DIR"] = tmp
            try:
                found = stt_models.find_caption_models()
            finally:
                if old is None:
                    os.environ.pop("CALLSPEAK_MODELS_DIR", None)
                else:
                    os.environ["CALLSPEAK_MODELS_DIR"] = old
            self.assertIsNotNone(found)
            self.assertEqual(found.vad_model, root / "silero_vad.onnx")
            # small is preferred over base when both are present
            self.assertEqual(found.asr_model, root / "whisper" / "ggml-small.bin")

    def test_caption_models_missing_whisper_model(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            (Path(tmp) / "silero_vad.onnx").write_bytes(b"x")
            self.assertIsNone(stt_models.find_whisper_model(Path(tmp)))

    def test_speech_segmenter_emits_utterance_after_pause(self) -> None:
        seg = SpeechSegmenter(pad=0.064)  # 2 windows of pre-roll / tail
        win = lambda v: np.full(512, v, dtype=np.float32)  # noqa: E731
        out: list[np.ndarray] = []
        for _ in range(5):
            out += seg.accept(win(0.0), 0.05)
        self.assertFalse(seg.is_speech)
        for _ in range(20):
            out += seg.accept(win(1.0), 0.9)
        self.assertTrue(seg.is_speech)
        self.assertIsNotNone(seg.current_segment())
        for _ in range(30):
            out += seg.accept(win(0.0), 0.05)
        self.assertFalse(seg.is_speech)
        self.assertEqual(len(out), 1)
        # 2 pre-roll windows + 20 speech windows + 2 trailing windows
        self.assertEqual(out[0].size, 24 * 512)

    def test_speech_segmenter_ignores_short_blips_and_splits_long_speech(self) -> None:
        win = np.ones(512, dtype=np.float32)
        seg = SpeechSegmenter()
        out = seg.accept(win, 0.9)
        for _ in range(30):
            out += seg.accept(win * 0, 0.0)
        self.assertEqual(out, [])

        seg = SpeechSegmenter(max_speech=1.0)
        out = []
        for _ in range(70):
            out += seg.accept(win, 0.9)
        self.assertGreaterEqual(len(out), 2)
        self.assertTrue(seg.is_speech)
        self.assertEqual(len(seg.flush()), 1)

    def test_clean_whisper_text_drops_tags_and_hallucinations(self) -> None:
        self.assertEqual(clean_whisper_text("  상담원 연결은   0번 "), "상담원 연결은 0번")
        self.assertEqual(clean_whisper_text("[BLANK_AUDIO]"), "")
        self.assertEqual(clean_whisper_text("(음악)"), "")
        self.assertEqual(clean_whisper_text("시청해 주셔서 감사합니다."), "")
        self.assertEqual(clean_whisper_text("Thank you for watching!"), "")
        self.assertEqual(clean_whisper_text("감사합니다."), "감사합니다.")

    def test_partial_audio_context_is_bounded(self) -> None:
        self.assertEqual(partial_audio_context(16_000), 256)
        self.assertEqual(partial_audio_context(16_000 * 5), 378)
        self.assertEqual(partial_audio_context(16_000 * 40), 1500)

    def test_caption_engine_turns_segments_into_captions(self) -> None:
        class FakeRecognizer:
            def __init__(self) -> None:
                self.calls: list[tuple[int, bool]] = []

            def transcribe(self, samples: np.ndarray, partial: bool) -> str:
                self.calls.append((samples.size, partial))
                return "[BLANK_AUDIO]" if samples.size < 1000 else "안녕하세요"

        class FakeVad:
            def __init__(self) -> None:
                self.blocks = 0

            def accept_waveform(self, samples: np.ndarray) -> list[np.ndarray]:
                self.blocks += 1
                if self.blocks == 3:
                    return [np.zeros(500, dtype=np.float32), np.zeros(16_000, dtype=np.float32)]
                return []

            def is_speech_detected(self) -> bool:
                return False

            def current_segment(self) -> np.ndarray | None:
                return None

            def flush(self) -> list[np.ndarray]:
                return [np.zeros(8_000, dtype=np.float32)]

            def reset(self) -> None:
                self.blocks = 0

        finals: list[str] = []
        partials: list[str] = []
        engine = CaptionEngine(on_partial=partials.append, on_final=finals.append)
        recognizer = FakeRecognizer()
        engine._recognizer = recognizer
        engine._vad = FakeVad()
        engine._running.set()
        for _ in range(4):
            engine._queue.put((np.zeros(800, dtype=np.float32), 16_000.0))
        engine._queue.put(None)
        engine._process_loop()
        self.assertEqual(finals, ["안녕하세요", "안녕하세요"])
        self.assertEqual(recognizer.calls, [(500, False), (16_000, False), (8_000, False)])
        self.assertEqual(partials[-1], "")

    def test_transcript_uses_caption_label(self) -> None:
        entry = TranscriptEntry(text="상담원 연결은 0번", output_mode=OutputMode.LOCAL_PREVIEW, label=CAPTION_LABEL)
        text = format_transcript_text([entry])
        self.assertIn(f"({CAPTION_LABEL})", text)


if __name__ == "__main__":
    unittest.main()
