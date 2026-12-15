import Foundation

public enum FeedbackGuard {
    /// Evaluates routing configuration to prevent audio feedback loops, howling,
    /// and accidental echo of remote callers back into the virtual microphone.
    public static func validate(
        mode: OutputMode,
        virtualOutputDevice: AudioDeviceInfo?,
        monitorDevice: AudioDeviceInfo?,
        microphoneDevice: AudioDeviceInfo?,
        enableMonitoring: Bool,
        language: AppLanguage = .korean
    ) -> FeedbackGuardResult {
        let en = (language == .english)
        var warnings: [String] = []

        switch mode {
        case .localPreview:
            guard let monitor = monitorDevice, monitor.canOutput else {
                return FeedbackGuardResult(
                    isBlocked: true,
                    blockingReason: en
                        ? "No speaker or headphone output device available for local preview."
                        : "로컬 미리 듣기에 사용할 출력 장치(스피커 또는 헤드폰)가 없습니다.",
                    warnings: []
                )
            }
            if monitor.isVirtual {
                warnings.append(
                    en
                        ? "A virtual device is selected for preview. Pick speakers or headphones to hear it locally."
                        : "미리 듣기 출력으로 가상 오디오 장치가 선택되어 있습니다. 내 귀로 들으려면 스피커 또는 헤드폰을 선택하세요."
                )
            }
            return FeedbackGuardResult(isBlocked: false, blockingReason: nil, warnings: warnings)

        case .callTTSOnly, .callMixedWithMic:
            guard let virtualOut = virtualOutputDevice, virtualOut.canOutput else {
                return FeedbackGuardResult(
                    isBlocked: true,
                    blockingReason: en
                        ? "No virtual audio device (e.g., BlackHole 2ch) selected for call output. Install and select one first."
                        : "통화 전달용 가상 오디오 장치(예: BlackHole 2ch)가 선택되어 있지 않습니다. 먼저 가상 오디오 장치를 설치하고 선택하세요.",
                    warnings: []
                )
            }

            if !virtualOut.isBidirectionalVirtual {
                warnings.append(
                    en
                        ? "Selected output '\(virtualOut.name)' is not a bidirectional virtual audio device (e.g., BlackHole 2ch). Verify your call app can select it as a mic."
                        : "선택한 통화 출력 장치(\(virtualOut.name))가 양방향 가상 오디오 장치(예: BlackHole 2ch)가 아닙니다. 통화 앱의 마이크로 선택할 수 있는지 확인하세요."
                )
            }

            if virtualOut.isDefaultOutput {
                warnings.append(
                    en
                        ? "Loop Warning: '\(virtualOut.name)' is currently set as macOS Default Output. Keep macOS output on speakers or headphones to prevent remote voice echo."
                        : "루프 주의: '\(virtualOut.name)'가 현재 macOS 시스템 기본 출력으로 설정되어 있습니다. 상대방 음성이 다시 마이크로 들어가는 오디오 루프를 막으려면 macOS 사운드 출력은 스피커 또는 헤드폰으로 유지하세요."
                )
            }

            if enableMonitoring {
                if let monitor = monitorDevice, monitor.uid == virtualOut.uid {
                    return FeedbackGuardResult(
                        isBlocked: true,
                        blockingReason: en
                            ? "Monitor device and call virtual output are identical. Select speakers or headphones for monitoring."
                            : "모니터링 장치와 통화 전달 가상 장치가 동일합니다. 중복 출력과 루프를 막기 위해 모니터링은 스피커나 헤드폰으로 선택하세요.",
                        warnings: warnings
                    )
                }
            }

            if mode == .callMixedWithMic {
                guard let mic = microphoneDevice, mic.canInput else {
                    return FeedbackGuardResult(
                        isBlocked: true,
                        blockingReason: en
                            ? "Select a physical microphone input for Mic + TTS Mix mode."
                            : "마이크 혼합 모드에서는 실제 마이크 입력 장치를 선택해야 합니다.",
                        warnings: warnings
                    )
                }

                if mic.uid == virtualOut.uid {
                    return FeedbackGuardResult(
                        isBlocked: true,
                        blockingReason: en
                            ? "Audio Loop Blocked: Cannot use the same device ('\(mic.name)') for both mic input and call output."
                            : "오디오 루프 차단: 실제 마이크 입력과 통화 출력에 동일한 장치('\(mic.name)')를 사용할 수 없습니다.",
                        warnings: warnings
                    )
                }

                if mic.isVirtual {
                    return FeedbackGuardResult(
                        isBlocked: true,
                        blockingReason: en
                            ? "Audio Loop Blocked: Virtual device ('\(mic.name)') cannot be used as physical mic input. Select a real microphone."
                            : "오디오 루프 차단: 가상 오디오 장치('\(mic.name)')는 실제 마이크 입력으로 선택할 수 없습니다. 물리 마이크나 헤드셋을 선택하세요.",
                        warnings: warnings
                    )
                }

                if enableMonitoring, let monitor = monitorDevice, monitor.isBuiltInSpeaker, mic.isBuiltInMic {
                    warnings.append(
                        en
                            ? "Howling Warning: Using built-in speakers and built-in mic together may cause echo. Headphones are recommended."
                            : "하울링 주의: 내장 스피커 모니터링과 내장 마이크를 동시에 사용하면 에코·하울링이 발생할 수 있습니다. 이어폰 또는 헤드폰 사용을 권장합니다."
                    )
                }
            }

            return FeedbackGuardResult(isBlocked: false, blockingReason: nil, warnings: warnings)
        }
    }
}
