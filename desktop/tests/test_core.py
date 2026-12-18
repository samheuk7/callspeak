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
            (root / "sensevoice").mkdir()
            for f in ("sensevoice/model.int8.onnx", "sensevoice/tokens.txt", "silero_vad.onnx"):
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

    def test_transcript_uses_caption_label(self) -> None:
        entry = TranscriptEntry(text="상담원 연결은 0번", output_mode=OutputMode.LOCAL_PREVIEW, label=CAPTION_LABEL)
        text = format_transcript_text([entry])
        self.assertIn(f"({CAPTION_LABEL})", text)


if __name__ == "__main__":
    unittest.main()
