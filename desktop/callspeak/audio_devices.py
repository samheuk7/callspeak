from __future__ import annotations

from .models import AudioDeviceInfo

VIRTUAL_KEYWORDS = (
    "blackhole",
    "existentialaudio",
    "vb-cable",
    "vbcable",
    "cable input",
    "cable output",
    "voicemeeter",
    "callspeak",
    "virtual",
    "loopback",
    "null sink",
    "soundflower",
)


def is_virtual_device_name(name: str) -> bool:
    lower = name.lower()
    return any(kw in lower for kw in VIRTUAL_KEYWORDS)


class AudioDeviceManager:
    """Enumerates audio input/output devices across Windows, Linux, and macOS via PortAudio."""

    def fetch_devices(self) -> list[AudioDeviceInfo]:
        try:
            import sounddevice as sd
        except Exception:
            return []

        try:
            raw_devices = sd.query_devices()
            hostapis = sd.query_hostapis()
            default_in, default_out = sd.default.device
        except Exception:
            return []

        devices: list[AudioDeviceInfo] = []
        for idx, dev in enumerate(raw_devices):
            in_ch = int(dev.get("max_input_channels", 0))
            out_ch = int(dev.get("max_output_channels", 0))
            if in_ch <= 0 and out_ch <= 0:
                continue

            host_idx = int(dev.get("hostapi", 0))
            host_name = (
                str(hostapis[host_idx].get("name", ""))
                if 0 <= host_idx < len(hostapis)
                else ""
            )
            name = str(dev.get("name", f"Device {idx}"))
            devices.append(
                AudioDeviceInfo(
                    index=idx,
                    name=name,
                    hostapi=host_name,
                    max_input_channels=in_ch,
                    max_output_channels=out_ch,
                    default_samplerate=float(dev.get("default_samplerate", 48000.0)),
                    is_virtual=is_virtual_device_name(name),
                    is_default_output=(idx == default_out),
                    is_default_input=(idx == default_in),
                )
            )

        devices.sort(key=lambda d: (not d.is_virtual, d.name.lower()))
        return devices
