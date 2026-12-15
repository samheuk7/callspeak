from __future__ import annotations

import platform
import shutil
import subprocess


class LinuxVirtualMicManager:
    """Automatically creates a zero-driver-install virtual microphone on Linux (PipeWire / PulseAudio).

    Creates:
      - Null Sink: `callspeak_sink` ("CallSpeak Virtual Output")
      - Remapped Source: `callspeak_mic` ("CallSpeak Virtual Mic") pointing to `callspeak_sink.monitor`

    Call apps (Discord, Zoom, Meet, Chrome, Firefox, etc.) immediately see "CallSpeak Virtual Mic"
    in their microphone selector without installing any third-party kernel driver.
    """

    SINK_NAME = "callspeak_sink"
    SOURCE_NAME = "callspeak_mic"

    def __init__(self) -> None:
        self._sink_module_id: str | None = None
        self._source_module_id: str | None = None

    @staticmethod
    def is_supported() -> bool:
        return platform.system() == "Linux" and shutil.which("pactl") is not None

    def ensure_virtual_mic(self) -> tuple[bool, str]:
        if not self.is_supported():
            return False, "PipeWire/PulseAudio(pactl)를 사용할 수 없는 환경입니다."

        # Check if sink already exists
        sinks = self._run(["pactl", "list", "short", "sinks"])
        if self.SINK_NAME not in sinks:
            res = subprocess.run(
                [
                    "pactl",
                    "load-module",
                    "module-null-sink",
                    f"sink_name={self.SINK_NAME}",
                    "sink_properties=device.description=CallSpeak_Virtual_Output",
                ],
                capture_output=True,
                text=True,
                check=False,
            )
            if res.returncode != 0:
                return False, f"가상 출력 싱크 생성 실패: {res.stderr.strip()}"
            self._sink_module_id = res.stdout.strip()

        sources = self._run(["pactl", "list", "short", "sources"])
        if self.SOURCE_NAME not in sources:
            res = subprocess.run(
                [
                    "pactl",
                    "load-module",
                    "module-remap-source",
                    f"master={self.SINK_NAME}.monitor",
                    f"source_name={self.SOURCE_NAME}",
                    "source_properties=device.description=CallSpeak_Virtual_Mic",
                ],
                capture_output=True,
                text=True,
                check=False,
            )
            if res.returncode != 0:
                return False, f"가상 마이크 생성 실패: {res.stderr.strip()}"
            self._source_module_id = res.stdout.strip()

        return True, "Linux 가상 마이크(CallSpeak Virtual Mic) 준비 완료"

    def teardown(self) -> None:
        if not self.is_supported():
            return
        for mod_id in (self._source_module_id, self._sink_module_id):
            if mod_id:
                subprocess.run(["pactl", "unload-module", mod_id], capture_output=True, check=False)
        self._source_module_id = None
        self._sink_module_id = None

    @staticmethod
    def _run(cmd: list[str]) -> str:
        res = subprocess.run(cmd, capture_output=True, text=True, check=False)
        return res.stdout if res.returncode == 0 else ""
