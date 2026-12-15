from __future__ import annotations

import io
import os
import platform
import shutil
import subprocess
import tempfile
import wave

from .models import VoiceInfo

try:
    import numpy as np
except Exception:  # pragma: no cover
    np = None  # type: ignore[assignment]


class OfflineTTSEngine:
    """Synthesizes Korean & English text into in-memory 48kHz stereo float32 PCM using OS-native offline TTS.

    - Windows: System.Speech (SAPI5 / OneCore voices)
    - Linux: espeak-ng / piper (offline)
    - macOS: `say` (offline)
    """

    TARGET_SAMPLE_RATE = 48_000

    def list_voices(self) -> list[VoiceInfo]:
        system = platform.system()
        if system == "Windows":
            return self._list_windows_voices()
        if system == "Linux":
            return self._list_linux_voices()
        if system == "Darwin":
            return self._list_macos_voices()
        return []

    def synthesize_stereo_48k(
        self,
        text: str,
        voice_id: str | None = None,
        rate_multiplier: float = 1.0,
    ) -> tuple[object, int]:
        """Returns (numpy float32 ndarray of shape (N, 2), sample_rate=48000)."""
        if np is None:
            raise RuntimeError("numpy 패키지가 필요합니다.")

        system = platform.system()
        with tempfile.NamedTemporaryFile(suffix=".wav", delete=False) as tmp:
            wav_path = tmp.name

        try:
            if system == "Windows":
                self._synthesize_windows_wav(text, wav_path, voice_id, rate_multiplier)
            elif system == "Linux":
                self._synthesize_linux_wav(text, wav_path, voice_id, rate_multiplier)
            elif system == "Darwin":
                self._synthesize_macos_wav(text, wav_path, voice_id, rate_multiplier)
            else:
                raise RuntimeError(f"지원되지 않는 운영체제입니다: {system}")

            return self.load_wav_as_stereo_48k(wav_path)
        finally:
            try:
                os.remove(wav_path)
            except OSError:
                pass

    @classmethod
    def load_wav_as_stereo_48k(cls, wav_path: str) -> tuple[object, int]:
        if np is None:
            raise RuntimeError("numpy 패키지가 필요합니다.")

        with wave.open(wav_path, "rb") as wf:
            n_channels = wf.getnchannels()
            sampwidth = wf.getsampwidth()
            framerate = wf.getframerate()
            raw = wf.readframes(wf.getnframes())

        if sampwidth == 2:
            samples = np.frombuffer(raw, dtype=np.int16).astype(np.float32) / 32768.0
        elif sampwidth == 4:
            samples = np.frombuffer(raw, dtype=np.int32).astype(np.float32) / 2147483648.0
        elif sampwidth == 1:
            samples = (np.frombuffer(raw, dtype=np.uint8).astype(np.float32) - 128.0) / 128.0
        else:
            raise RuntimeError(f"지원되지 않는 WAV 샘플 폭입니다: {sampwidth}")

        if n_channels == 1:
            stereo = np.column_stack((samples, samples))
        else:
            reshaped = samples.reshape(-1, n_channels)
            stereo = reshaped[:, :2].copy()

        if framerate != cls.TARGET_SAMPLE_RATE and len(stereo) > 1:
            stereo = cls.resample_linear(stereo, framerate, cls.TARGET_SAMPLE_RATE)

        return stereo.astype(np.float32), cls.TARGET_SAMPLE_RATE

    @staticmethod
    def resample_linear(stereo: object, src_rate: int, dst_rate: int) -> object:
        if np is None or src_rate <= 0 or src_rate == dst_rate:
            return stereo
        arr = np.asarray(stereo, dtype=np.float32)
        src_len = arr.shape[0]
        dst_len = max(1, int(round(src_len * (dst_rate / float(src_rate)))))
        src_x = np.linspace(0.0, 1.0, src_len, endpoint=False)
        dst_x = np.linspace(0.0, 1.0, dst_len, endpoint=False)
        left = np.interp(dst_x, src_x, arr[:, 0])
        right = np.interp(dst_x, src_x, arr[:, 1])
        return np.column_stack((left, right)).astype(np.float32)

    # --- Platform backends ---

    def _list_windows_voices(self) -> list[VoiceInfo]:
        script = (
            "Add-Type -AssemblyName System.Speech; "
            "$s = New-Object System.Speech.Synthesis.SpeechSynthesizer; "
            "$s.GetInstalledVoices() | ForEach-Object { "
            "$v = $_.VoiceInfo; Write-Output ($v.Name + '|' + $v.Culture.Name) }"
        )
        res = subprocess.run(
            ["powershell", "-NoProfile", "-Command", script],
            capture_output=True,
            text=True,
            check=False,
        )
        voices: list[VoiceInfo] = []
        for line in res.stdout.splitlines():
            if "|" in line:
                name, lang = line.split("|", 1)
                voices.append(VoiceInfo(id=name.strip(), name=name.strip(), language=lang.strip(), engine="SAPI5"))
        return voices

    def _synthesize_windows_wav(
        self, text: str, wav_path: str, voice_id: str | None, rate_multiplier: float
    ) -> None:
        # SAPI5 Rate range: -10 .. +10 (0 = default 1.0x)
        sapi_rate = max(-10, min(10, int(round((rate_multiplier - 1.0) * 8.0))))
        env = os.environ.copy()
        env["CALLSPEAK_TEXT"] = text
        env["CALLSPEAK_WAV"] = wav_path
        env["CALLSPEAK_VOICE"] = voice_id or ""
        env["CALLSPEAK_RATE"] = str(sapi_rate)

        script = (
            "Add-Type -AssemblyName System.Speech; "
            "$s = New-Object System.Speech.Synthesis.SpeechSynthesizer; "
            "if ($env:CALLSPEAK_VOICE) { try { $s.SelectVoice($env:CALLSPEAK_VOICE) } catch {} }; "
            "$s.Rate = [int]$env:CALLSPEAK_RATE; "
            "$s.SetOutputToWaveFile($env:CALLSPEAK_WAV); "
            "$s.Speak($env:CALLSPEAK_TEXT); "
            "$s.Dispose();"
        )
        res = subprocess.run(
            ["powershell", "-NoProfile", "-Command", script],
            capture_output=True,
            text=True,
            env=env,
            check=False,
        )
        if res.returncode != 0:
            raise RuntimeError(f"Windows 음성 합성 실패: {res.stderr.strip()}")

    def _list_linux_voices(self) -> list[VoiceInfo]:
        voices: list[VoiceInfo] = []
        if shutil.which("espeak-ng"):
            voices.extend(
                [
                    VoiceInfo(id="ko", name="Korean (espeak-ng)", language="ko-KR", engine="espeak-ng"),
                    VoiceInfo(id="en-us", name="English US (espeak-ng)", language="en-US", engine="espeak-ng"),
                    VoiceInfo(id="en-gb", name="English UK (espeak-ng)", language="en-GB", engine="espeak-ng"),
                ]
            )
        return voices

    def _synthesize_linux_wav(
        self, text: str, wav_path: str, voice_id: str | None, rate_multiplier: float
    ) -> None:
        if not shutil.which("espeak-ng"):
            raise RuntimeError("Linux 오프라인 음성 합성기(espeak-ng)가 설치되어 있지 않습니다.")
        wpm = max(90, min(320, int(round(165 * rate_multiplier))))
        selected_voice = voice_id or self._detect_default_lang_code(text)
        res = subprocess.run(
            ["espeak-ng", "-v", selected_voice, "-s", str(wpm), "-w", wav_path, "--", text],
            capture_output=True,
            text=True,
            check=False,
        )
        if res.returncode != 0:
            raise RuntimeError(f"Linux 음성 합성 실패: {res.stderr.strip()}")

    def _list_macos_voices(self) -> list[VoiceInfo]:
        res = subprocess.run(["say", "-v", "?"], capture_output=True, text=True, check=False)
        voices: list[VoiceInfo] = []
        for line in res.stdout.splitlines():
            parts = line.split()
            if len(parts) >= 2:
                lang = parts[1]
                if lang.startswith(("ko", "en")):
                    name = parts[0]
                    voices.append(VoiceInfo(id=name, name=name, language=lang.replace("_", "-"), engine="macOS"))
        return voices

    def _synthesize_macos_wav(
        self, text: str, wav_path: str, voice_id: str | None, rate_multiplier: float
    ) -> None:
        wpm = max(110, min(340, int(round(190 * rate_multiplier))))
        cmd = ["say", "-r", str(wpm), "--data-format=LEI16@48000", "--file-format=WAVE", "-o", wav_path]
        if voice_id:
            cmd.extend(["-v", voice_id])
        cmd.append(text)
        res = subprocess.run(cmd, capture_output=True, text=True, check=False)
        if res.returncode != 0:
            raise RuntimeError(f"macOS 음성 합성 실패: {res.stderr.strip()}")

    @staticmethod
    def _detect_default_lang_code(text: str) -> str:
        for ch in text:
            if "\uac00" <= ch <= "\ud7a3":
                return "ko"
        return "en-us"
