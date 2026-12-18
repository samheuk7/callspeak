"""Offline live call captions for Windows, Linux and Intel macOS.

Pipeline (all on-device, no network):
    audio source (loopback / input device)
      -> mono -> 16 kHz resample -> DialogueEnhancer (Strix-derived boost)
      -> Silero VAD (speech segmentation)
      -> SenseVoice (Korean/English ASR via sherpa-onnx)

SenseVoice is a non-streaming model, so live feedback comes from re-decoding the
in-progress speech segment about once a second (partial text); the full segment is
decoded once more when the speaker pauses (final text). It stays accurate on
narrow-band telephone / ARS audio, where the streaming Korean zipformer returned nothing.
"""

from __future__ import annotations

from dataclasses import dataclass
import platform
import queue
import threading
import time
from typing import Callable

import numpy as np

from .dsp import TARGET_SAMPLE_RATE, DialogueEnhancer, StreamingResampler, to_mono
from .stt_models import CaptionModelPaths, find_caption_models

LOOPBACK_SOURCE_ID = "__system_loopback__"

ARS_FILLER_ONLY = {"", ".", ",", "?", "!", "음", "어", "아", "네.", "음."}


@dataclass(frozen=True)
class CaptionSourceOption:
    id: str  # LOOPBACK_SOURCE_ID or input device name
    title: str


def caption_source_options(input_device_names: list[str]) -> list[CaptionSourceOption]:
    options: list[CaptionSourceOption] = []
    if platform.system() in ("Windows", "Linux") and _soundcard_available():
        options.append(CaptionSourceOption(LOOPBACK_SOURCE_ID, "시스템 소리 (스피커 출력 캡처)"))
    for name in input_device_names:
        options.append(CaptionSourceOption(name, f"입력 장치: {name}"))
    return options


def _soundcard_available() -> bool:
    try:
        import soundcard  # noqa: F401
        return True
    except Exception:
        return False


class CaptionEngine:
    """Thread-based live caption engine. Callbacks are invoked from a worker thread."""

    PARTIAL_INTERVAL_S = 0.9
    MIN_PARTIAL_AUDIO_S = 0.5

    def __init__(
        self,
        *,
        on_partial: Callable[[str], None],
        on_final: Callable[[str], None],
        on_level: Callable[[float], None] | None = None,
        on_error: Callable[[str], None] | None = None,
        language: str = "ko",
        num_threads: int = 2,
        models: CaptionModelPaths | None = None,
    ) -> None:
        self.on_partial = on_partial
        self.on_final = on_final
        self.on_level = on_level or (lambda _lv: None)
        self.on_error = on_error or (lambda _msg: None)
        self.language = language
        self.num_threads = num_threads
        self.models = models

        self._recognizer = None
        self._vad = None
        self._queue: queue.Queue[tuple[np.ndarray, float] | None] = queue.Queue(maxsize=400)
        self._worker: threading.Thread | None = None
        self._capture: _CaptureBase | None = None
        self._running = threading.Event()

    # ---------------------------------------------------------------- setup

    @staticmethod
    def models_available() -> bool:
        return find_caption_models() is not None

    def _load_models(self) -> None:
        import sherpa_onnx

        paths = self.models or find_caption_models()
        if paths is None:
            raise RuntimeError(
                "자막 인식 모델을 찾을 수 없습니다. 설치 파일을 다시 설치하거나 "
                "scripts/fetch-stt-models 스크립트로 models 폴더를 준비해 주세요."
            )
        self.models = paths
        if self._recognizer is None:
            self._recognizer = sherpa_onnx.OfflineRecognizer.from_sense_voice(
                model=str(paths.asr_model),
                tokens=str(paths.tokens),
                num_threads=self.num_threads,
                language=self.language,
                use_itn=True,
            )
        cfg = sherpa_onnx.VadModelConfig()
        cfg.silero_vad.model = str(paths.vad_model)
        cfg.silero_vad.threshold = 0.45
        cfg.silero_vad.min_silence_duration = 0.45
        cfg.silero_vad.min_speech_duration = 0.25
        cfg.silero_vad.max_speech_duration = 12.0
        cfg.silero_vad.window_size = 512
        cfg.sample_rate = TARGET_SAMPLE_RATE
        cfg.num_threads = 1
        self._vad = sherpa_onnx.VoiceActivityDetector(cfg, buffer_size_in_seconds=60)

    # ---------------------------------------------------------------- control

    def start(self, source_id: str, input_device_index: int | None = None) -> None:
        self.stop()
        self._load_models()
        self._drain_queue()
        self._running.set()
        self._worker = threading.Thread(target=self._run, name="CallSpeakCaptions", daemon=True)
        self._worker.start()

        if source_id == LOOPBACK_SOURCE_ID:
            self._capture = _LoopbackCapture(self._push_audio, self._capture_failed)
        else:
            self._capture = _InputDeviceCapture(self._push_audio, self._capture_failed, input_device_index)
        try:
            self._capture.start()
        except Exception as exc:
            self.stop()
            raise RuntimeError(f"오디오 캡처를 시작할 수 없습니다: {exc}") from exc

    def stop(self) -> None:
        if self._capture is not None:
            self._capture.stop()
            self._capture = None
        if self._worker is not None:
            self._running.clear()
            try:
                self._queue.put_nowait(None)
            except queue.Full:
                pass
            self._worker.join(timeout=3.0)
            self._worker = None

    @property
    def is_running(self) -> bool:
        return self._running.is_set()

    # ---------------------------------------------------------------- audio in

    def feed(self, samples: np.ndarray, sample_rate: float) -> None:
        """Push audio and wait for queue space (offline tests / --caption-test).
        Live capture uses the non-blocking _push_audio instead."""
        if self._running.is_set():
            self._queue.put((to_mono(samples), float(sample_rate)))

    def wait_until_idle(self, timeout: float = 30.0) -> None:
        deadline = time.monotonic() + timeout
        while self._queue.unfinished_tasks and time.monotonic() < deadline:
            time.sleep(0.02)

    def _push_audio(self, samples: np.ndarray, sample_rate: float) -> None:
        if not self._running.is_set():
            return
        try:
            self._queue.put_nowait((to_mono(samples), float(sample_rate)))
        except queue.Full:
            pass  # worker is behind; drop rather than block the audio thread

    def _capture_failed(self, message: str) -> None:
        self.on_error(message)

    def _drain_queue(self) -> None:
        while True:
            try:
                self._queue.get_nowait()
            except queue.Empty:
                return

    # ---------------------------------------------------------------- worker

    def _run(self) -> None:
        try:
            self._process_loop()
        except Exception as exc:  # pragma: no cover - surfaced to UI
            self._running.clear()
            self.on_error(f"자막 인식 오류: {exc}")

    def _process_loop(self) -> None:
        vad = self._vad
        self._resampler: StreamingResampler | None = None
        self._enhancer = DialogueEnhancer()
        self._pending = np.zeros(0, dtype=np.float32)
        self._last_partial_at = 0.0
        self._last_partial_text = ""
        self._last_level_at = 0.0

        while True:
            item = self._queue.get()
            try:
                if item is None or not self._running.is_set():
                    break
                self._process_block(vad, *item)
            finally:
                self._queue.task_done()

        # Flush whatever is still being spoken when captions are stopped.
        try:
            vad.flush()
            while not vad.empty():
                seg = np.asarray(vad.front.samples, dtype=np.float32)
                vad.pop()
                text = self._decode(seg)
                if text:
                    self.on_final(text)
            vad.reset()
        except Exception:
            pass
        self.on_partial("")

    def _process_block(self, vad, samples: np.ndarray, rate: float) -> None:
        window = 512
        if self._resampler is None or self._resampler.input_rate != rate:
            self._resampler = StreamingResampler(rate)
        audio = self._enhancer.process(self._resampler.process(samples))
        if audio.size == 0:
            return

        now = time.monotonic()
        if now - self._last_level_at >= 0.06:
            self._last_level_at = now
            self.on_level(float(min(1.0, np.sqrt(np.mean(samples * samples)) * 4.0)))

        pending = np.concatenate([self._pending, audio])
        offset = 0
        while pending.size - offset >= window:
            vad.accept_waveform(pending[offset:offset + window])
            offset += window
            while not vad.empty():
                seg = np.asarray(vad.front.samples, dtype=np.float32)
                vad.pop()
                text = self._decode(seg)
                self._last_partial_text = ""
                if text:
                    self.on_final(text)
                else:
                    self.on_partial("")
        self._pending = pending[offset:]

        if vad.is_speech_detected() and now - self._last_partial_at >= self.PARTIAL_INTERVAL_S:
            current = self._current_segment(vad)
            if current is not None and current.size >= self.MIN_PARTIAL_AUDIO_S * TARGET_SAMPLE_RATE:
                self._last_partial_at = now
                text = self._decode(current)
                if text and text != self._last_partial_text:
                    self._last_partial_text = text
                    self.on_partial(text)

    @staticmethod
    def _current_segment(vad) -> np.ndarray | None:
        try:
            seg = vad.current_segment
            samples = getattr(seg, "samples", None)
            if samples is None:
                return None
            return np.asarray(samples, dtype=np.float32)
        except Exception:
            return None

    def _decode(self, samples: np.ndarray) -> str:
        stream = self._recognizer.create_stream()
        stream.accept_waveform(TARGET_SAMPLE_RATE, np.ascontiguousarray(samples, dtype=np.float32))
        self._recognizer.decode_stream(stream)
        text = " ".join(stream.result.text.split()).strip()
        if text in ARS_FILLER_ONLY:
            return ""
        return text


# ==================================================================== capture


class _CaptureBase:
    def __init__(self, push: Callable[[np.ndarray, float], None], fail: Callable[[str], None]) -> None:
        self.push = push
        self.fail = fail

    def start(self) -> None:  # pragma: no cover - hardware
        raise NotImplementedError

    def stop(self) -> None:  # pragma: no cover - hardware
        raise NotImplementedError


class _InputDeviceCapture(_CaptureBase):
    """Any PortAudio input: VB-Cable/BlackHole output, Stereo Mix, PulseAudio monitor, mic, …"""

    def __init__(self, push, fail, device_index: int | None) -> None:
        super().__init__(push, fail)
        self.device_index = device_index
        self._stream = None

    def start(self) -> None:
        import sounddevice as sd

        info = sd.query_devices(self.device_index, "input")
        channels = max(1, min(2, int(info.get("max_input_channels", 1))))
        rate = float(info.get("default_samplerate", 48000.0))

        def callback(indata, _frames, _time, status) -> None:
            self.push(indata.copy(), rate)

        self._stream = sd.InputStream(
            device=self.device_index,
            channels=channels,
            samplerate=rate,
            dtype="float32",
            blocksize=int(rate * 0.05),
            callback=callback,
        )
        self._stream.start()

    def stop(self) -> None:
        if self._stream is not None:
            try:
                self._stream.stop()
                self._stream.close()
            except Exception:
                pass
            self._stream = None


class _LoopbackCapture(_CaptureBase):
    """Captures what the default speaker plays (WASAPI loopback on Windows,
    PulseAudio/PipeWire monitor on Linux) via the `soundcard` package."""

    RATE = 48_000

    def __init__(self, push, fail) -> None:
        super().__init__(push, fail)
        self._thread: threading.Thread | None = None
        self._stop = threading.Event()
        self._ready = threading.Event()
        self._start_error: str | None = None

    def start(self) -> None:
        self._stop.clear()
        self._ready.clear()
        self._start_error = None
        self._thread = threading.Thread(target=self._run, name="CallSpeakLoopback", daemon=True)
        self._thread.start()
        self._ready.wait(timeout=5.0)
        if self._start_error:
            raise RuntimeError(self._start_error)

    def _run(self) -> None:
        try:
            import soundcard as sc

            speaker = sc.default_speaker()
            mic = sc.get_microphone(id=str(speaker.name), include_loopback=True)
            block = int(self.RATE * 0.05)
            with mic.recorder(samplerate=self.RATE, channels=2, blocksize=block) as rec:
                self._ready.set()
                while not self._stop.is_set():
                    data = rec.record(numframes=block)
                    self.push(np.asarray(data, dtype=np.float32), float(self.RATE))
        except Exception as exc:
            if not self._ready.is_set():
                self._start_error = f"시스템 소리 캡처 실패: {exc}"
                self._ready.set()
            else:
                self.fail(f"시스템 소리 캡처가 중단되었습니다: {exc}")

    def stop(self) -> None:
        self._stop.set()
        if self._thread is not None:
            self._thread.join(timeout=2.0)
            self._thread = None
