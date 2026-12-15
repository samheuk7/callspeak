from __future__ import annotations

from .models import AudioDeviceInfo, FeedbackGuardResult, OutputMode


class FeedbackGuard:
    """Prevents audio feedback loops and howling before starting playback."""

    @staticmethod
    def validate(
        mode: OutputMode,
        virtual_output: AudioDeviceInfo | None,
        monitor_output: AudioDeviceInfo | None,
        microphone_input: AudioDeviceInfo | None,
        enable_monitoring: bool,
    ) -> FeedbackGuardResult:
        warnings: list[str] = []

        if mode == OutputMode.LOCAL_PREVIEW:
            if monitor_output is None or not monitor_output.can_output:
                return FeedbackGuardResult(
                    blocking_reason="로컬 미리 듣기에 사용할 출력 장치(스피커 또는 헤드폰)가 없습니다."
                )
            return FeedbackGuardResult()

        if virtual_output is None or not virtual_output.can_output:
            return FeedbackGuardResult(
                blocking_reason=(
                    "통화 전달용 가상 오디오 장치가 선택되지 않았습니다. "
                    "(macOS: BlackHole 2ch / Windows: VB-Cable / Linux: CallSpeak Virtual Mic)"
                )
            )

        if virtual_output.is_default_output:
            warnings.append(
                "루프 주의: 가상 오디오 장치가 시스템 기본 출력으로 설정되어 있습니다. "
                "시스템 기본 출력은 내 스피커 또는 헤드폰으로 유지하세요."
            )

        if mode == OutputMode.CALL_MIXED_WITH_MIC:
            if microphone_input is None or not microphone_input.can_input:
                return FeedbackGuardResult(
                    blocking_reason="마이크 + TTS 혼합 모드에서는 실제 물리 마이크 입력 장치를 선택해야 합니다."
                )
            if microphone_input.is_virtual:
                return FeedbackGuardResult(
                    blocking_reason="오디오 루프 방지: 가상 오디오 장치는 실제 마이크 입력으로 선택할 수 없습니다."
                )
            if microphone_input.name == virtual_output.name:
                return FeedbackGuardResult(
                    blocking_reason="오디오 루프 방지: 가상 출력 장치와 마이크 입력 장치가 동일합니다."
                )
            if enable_monitoring and monitor_output is not None:
                lower_mon = monitor_output.name.lower()
                lower_mic = microphone_input.name.lower()
                if ("speaker" in lower_mon or "스피커" in lower_mon) and (
                    "microphone" in lower_mic or "마이크" in lower_mic or "built-in" in lower_mic
                ):
                    warnings.append(
                        "하울링 주의: 내장 스피커 모니터링과 내장 마이크를 동시에 쓰면 소리가 되울릴 수 있습니다. "
                        "이어폰 또는 헤드폰 사용을 권장합니다."
                    )

        return FeedbackGuardResult(warnings=tuple(warnings))
