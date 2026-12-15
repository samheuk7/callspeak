from __future__ import annotations

import math
import threading
from typing import Callable

from .models import AudioDeviceInfo, OutputMode

try:
    import numpy as np
except Exception:  # pragma: no cover
    np = None  # type: ignore[assignment]


class StereoRingBuffer:
    """Thread-safe stereo float32 ring buffer for mixing live physical microphone input into the virtual call output."""

    def __init__(self, capacity_frames: int = 48_000) -> None:
        self.capacity = max(4096, capacity_frames)
        self._lock = threading.Lock()
        self._left = [0.0] * self.capacity
        self._right = [0.0] * self.capacity
        self._read_idx = 0
        self._write_idx = 0
        self._available = 0

    def reset(self) -> None:
        with self._lock:
            self._read_idx = 0
            self._write_idx = 0
            self._available = 0

    def write(self, left: list[float], right: list[float]) -> None:
        n = min(len(left), len(right))
        if n <= 0:
            return
        with self._lock:
            free = self.capacity - self._available
            if n > free:
                drop = min(self._available, n - free)
                self._read_idx = (self._read_idx + drop) % self.capacity
                self._available -= drop
            frames_to_write = min(n, self.capacity)
            start = n - frames_to_write
            for i in range(frames_to_write):
                idx = (self._write_idx + i) % self.capacity
                self._left[idx] = float(left[start + i])
                self._right[idx] = float(right[start + i])
            self._write_idx = (self._write_idx + frames_to_write) % self.capacity
            self._available += frames_to_write

    def read(self, frame_count: int) -> tuple[list[float], list[float]]:
        if frame_count <= 0:
            return [], []
        out_l = [0.0] * frame_count
        out_r = [0.0] * frame_count
        with self._lock:
            to_read = min(frame_count, self._available)
            for i in range(to_read):
                idx = (self._read_idx + i) % self.capacity
                out_l[i] = self._left[idx]
                out_r[i] = self._right[idx]
            self._read_idx = (self._read_idx + to_read) % self.capacity
            self._available -= to_read
        return out_l, out_r


class CrossPlatformAudioRouter:
    """Streams synthesized 48kHz stereo PCM to virtual call output and/or local speaker monitor.

    Supports immediate generation-token cancellation (no overlapping voices), pause/resume,
    real-time RMS metering, and live physical microphone mixing strictly into the call output
    (never looped into the local speaker monitor).
    """

    SAMPLE_RATE = 48_000
    BLOCK_SIZE = 1024

    def __init__(self) -> None:
        self._lock = threading.Lock()
        self._generation = 0
        self._paused = False
        self._tts_volume = 0.85
        self._mic_volume = 0.85
        self._mic_ring = StereoRingBuffer(capacity_frames=48_000)
        self._mic_stream = None
        self._call_stream = None
        self._monitor_stream = None
        self.on_tts_level: Callable[[float], None] | None = None
        self.on_mic_level: Callable[[float], None] | None = None

    def set_volumes(self, tts_volume: float, mic_volume: float) -> None:
        with self._lock:
            self._tts_volume = max(0.0, min(1.0, tts_volume))
            self._mic_volume = max(0.0, min(1.0, mic_volume))

    def pause(self) -> None:
        with self._lock:
            self._paused = True
        if self.on_tts_level:
            self.on_tts_level(0.0)

    def resume(self) -> None:
        with self._lock:
            self._paused = False

    def stop_playback(self) -> None:
        with self._lock:
            self._generation += 1
            self._paused = False
        if self.on_tts_level:
            self.on_tts_level(0.0)

    def stop_all(self) -> None:
        self.stop_playback()
        self._stop_mic_bridge()

    def start_mic_bridge(self, mic_device: AudioDeviceInfo) -> None:
        import sounddevice as sd

        self._stop_mic_bridge()
        self._mic_ring.reset()

        def callback(indata, frames, _time, _status):
            if np is None or frames <= 0:
                return
            ch0 = indata[:, 0]
            ch1 = indata[:, 1] if indata.shape[1] > 1 else ch0
            self._mic_ring.write(ch0.tolist(), ch1.tolist())
            rms = float(np.sqrt(np.mean(ch0 * ch0))) if len(ch0) > 0 else 0.0
            if self.on_mic_level:
                self.on_mic_level(min(1.0, rms * 3.5))

        self._mic_stream = sd.InputStream(
            device=mic_device.index,
            samplerate=self.SAMPLE_RATE,
            channels=min(2, max(1, mic_device.max_input_channels)),
            blocksize=self.BLOCK_SIZE,
            dtype="float32",
            callback=callback,
        )
        self._mic_stream.start()

    def _stop_mic_bridge(self) -> None:
        if self._mic_stream is not None:
            try:
                self._mic_stream.stop()
                self._mic_stream.close()
            except Exception:
                pass
            self._mic_stream = None
        self._mic_ring.reset()
        if self.on_mic_level:
            self.on_mic_level(0.0)

    def play_pcm_blocking(
        self,
        stereo_pcm: object,
        mode: OutputMode,
        virtual_device: AudioDeviceInfo | None,
        monitor_device: AudioDeviceInfo | None,
        enable_monitoring: bool,
        expected_generation: int,
    ) -> bool:
        """Streams PCM frames in real time. Returns True if completed cleanly, False if cancelled."""
        import sounddevice as sd

        if np is None:
            raise RuntimeError("numpy 패키지가 필요합니다.")

        arr = np.asarray(stereo_pcm, dtype=np.float32)
        total_frames = arr.shape[0]
        if total_frames == 0:
            return True

        call_dev = virtual_device if mode.sends_to_call else None
        mon_dev = monitor_device if (not mode.sends_to_call or enable_monitoring) else None
        if call_dev is not None and mon_dev is not None and call_dev.index == mon_dev.index:
            mon_dev = None

        call_stream = None
        mon_stream = None
        try:
            if call_dev is not None:
                call_stream = sd.OutputStream(
                    device=call_dev.index,
                    samplerate=self.SAMPLE_RATE,
                    channels=min(2, max(1, call_dev.max_output_channels)),
                    blocksize=self.BLOCK_SIZE,
                    dtype="float32",
                )
                call_stream.start()

            if mon_dev is not None:
                mon_stream = sd.OutputStream(
                    device=mon_dev.index,
                    samplerate=self.SAMPLE_RATE,
                    channels=min(2, max(1, mon_dev.max_output_channels)),
                    blocksize=self.BLOCK_SIZE,
                    dtype="float32",
                )
                mon_stream.start()

            pos = 0
            while pos < total_frames:
                with self._lock:
                    if self._generation != expected_generation:
                        return False
                    paused = self._paused
                    tts_vol = self._tts_volume
                    mic_vol = self._mic_volume

                if paused:
                    silence = np.zeros((self.BLOCK_SIZE, 2), dtype=np.float32)
                    if call_stream is not None:
                        call_block = self._mix_mic_if_needed(silence, mode, mic_vol)
                        call_stream.write(call_block[:, : call_stream.channels])
                    else:
                        threading.Event().wait(0.03)
                    continue

                end = min(total_frames, pos + self.BLOCK_SIZE)
                chunk = arr[pos:end] * tts_vol
                pos = end

                rms = self.compute_rms_level(chunk)
                if self.on_tts_level:
                    self.on_tts_level(rms)

                if call_stream is not None:
                    call_block = self._mix_mic_if_needed(chunk, mode, mic_vol)
                    call_stream.write(call_block[:, : call_stream.channels])

                if mon_stream is not None:
                    # NEVER mix user's own microphone into local monitor to prevent echo!
                    mon_stream.write(chunk[:, : mon_stream.channels])

            return True
        finally:
            if self.on_tts_level:
                self.on_tts_level(0.0)
            for stream in (call_stream, mon_stream):
                if stream is not None:
                    try:
                        stream.stop()
                        stream.close()
                    except Exception:
                        pass

    def next_generation(self) -> int:
        with self._lock:
            self._generation += 1
            self._paused = False
            return self._generation

    def _mix_mic_if_needed(self, tts_block: object, mode: OutputMode, mic_vol: float) -> object:
        if not mode.uses_real_microphone or np is None:
            return tts_block
        n = tts_block.shape[0]
        ml, mr = self._mic_ring.read(n)
        mic_arr = np.column_stack((ml, mr)).astype(np.float32) * mic_vol
        return np.clip(tts_block + mic_arr, -1.0, 1.0)

    @staticmethod
    def compute_rms_level(stereo_chunk: object) -> float:
        if np is None or len(stereo_chunk) == 0:
            return 0.0
        ch0 = stereo_chunk[:, 0]
        rms = float(math.sqrt(float(np.mean(ch0 * ch0))))
        return min(1.0, rms * 3.0)
