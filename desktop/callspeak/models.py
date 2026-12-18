from __future__ import annotations

from dataclasses import dataclass, field
from enum import Enum
import uuid


class OutputMode(str, Enum):
    LOCAL_PREVIEW = "localPreview"
    CALL_TTS_ONLY = "callTTSOnly"
    CALL_MIXED_WITH_MIC = "callMixedWithMic"

    @property
    def title(self) -> str:
        return {
            OutputMode.LOCAL_PREVIEW: "내 스피커로 미리 듣기",
            OutputMode.CALL_TTS_ONLY: "통화 전달 (TTS 전용)",
            OutputMode.CALL_MIXED_WITH_MIC: "통화 전달 (마이크 + TTS 혼합)",
        }[self]

    @property
    def sends_to_call(self) -> bool:
        return self in (OutputMode.CALL_TTS_ONLY, OutputMode.CALL_MIXED_WITH_MIC)

    @property
    def uses_real_microphone(self) -> bool:
        return self == OutputMode.CALL_MIXED_WITH_MIC


@dataclass(frozen=True)
class VoiceInfo:
    id: str
    name: str
    language: str
    engine: str

    @property
    def display_title(self) -> str:
        return f"{self.name} ({self.language}) [{self.engine}]"


@dataclass(frozen=True)
class AudioDeviceInfo:
    index: int
    name: str
    hostapi: str
    max_input_channels: int
    max_output_channels: int
    default_samplerate: float
    is_virtual: bool
    is_default_output: bool = False
    is_default_input: bool = False

    @property
    def can_output(self) -> bool:
        return self.max_output_channels > 0

    @property
    def can_input(self) -> bool:
        return self.max_input_channels > 0


@dataclass
class QuickPhrase:
    title: str
    text: str
    shortcut_slot: int | None = None
    id: str = field(default_factory=lambda: str(uuid.uuid4()))


@dataclass
class AppSettings:
    output_mode: OutputMode = OutputMode.LOCAL_PREVIEW
    selected_voice_id: str | None = None
    rate_multiplier: float = 1.0  # 0.6 ~ 1.6
    tts_volume: float = 0.85
    mic_volume: float = 0.85
    enable_monitoring: bool = True
    virtual_output_device_name: str | None = None
    monitor_output_device_name: str | None = None
    microphone_input_device_name: str | None = None
    font_size: int = 16  # 14, 16, 20, 24
    app_language: str = "ko"  # "ko" or "en"
    caption_source_id: str | None = None  # live caption audio source (loopback or input device name)


@dataclass(frozen=True)
class FeedbackGuardResult:
    blocking_reason: str | None = None
    warnings: tuple[str, ...] = ()

    @property
    def is_blocked(self) -> bool:
        return self.blocking_reason is not None
