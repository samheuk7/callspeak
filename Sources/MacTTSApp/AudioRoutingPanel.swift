import AVFoundation
import MacTTSCore
import SwiftUI

struct AudioRoutingPanel: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var coordinator: TTSCoordinator
    @Binding var showSetupGuide: Bool

    private var theme: AppTheme { AppTheme(colorScheme: colorScheme) }
    private var lang: AppLanguage { coordinator.settings.appLanguage }

    private func t(_ ko: String, _ en: String) -> String {
        L10n.t(ko, en, lang: lang)
    }

    var body: some View {
        AppleCard(
            title: t("오디오 출력 및 통화 연결", "Audio Output & Call Routing"),
            systemImage: "phone.connection.fill",
            badgeColor: .teal,
            isExpanded: Binding(
                get: { coordinator.isSectionExpanded("settings.audio") },
                set: { coordinator.setSectionExpanded("settings.audio", $0) }
            )
        ) {
            VStack(alignment: .leading, spacing: 9) {
                Picker("Output Mode", selection: $coordinator.settings.outputMode) {
                    ForEach(OutputMode.allCases) { mode in
                        Text(mode.shortTitle(lang: lang)).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                Text(coordinator.settings.outputMode.summary(lang: lang))
                    .font(.system(size: 12.5))
                    .foregroundStyle(theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                if coordinator.settings.outputMode.sendsToCall {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(t("통화 전달 출력 장치 (가상 마이크)", "Call Output Device (Virtual Mic)"))
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(theme.textPrimary)
                            Spacer()
                            if !coordinator.hasVirtualAudioDevice {
                                Button(t("BlackHole 2ch 설치 안내", "Install BlackHole 2ch")) {
                                    showSetupGuide = true
                                }
                                .buttonStyle(.link)
                                .font(.system(size: 12, weight: .semibold))
                            }
                        }

                        Picker("Virtual Output", selection: Binding(
                            get: { coordinator.settings.selectedVirtualDeviceUID ?? "" },
                            set: { coordinator.settings.selectedVirtualDeviceUID = $0.isEmpty ? nil : $0 }
                        )) {
                            if coordinator.virtualOutputDevices.isEmpty {
                                Text(t("가상 오디오 장치 없음 (설치 필요)", "No virtual device (install required)")).tag("")
                            }
                            ForEach(coordinator.outputDevices) { device in
                                Text(device.displayLabel(lang: lang)).tag(device.uid)
                            }
                        }
                        .labelsHidden()
                    }

                    Toggle(t("통화 전달 시 내게도 들려주기 (모니터링)", "Also play on my speakers (Monitoring)"), isOn: $coordinator.settings.enableMonitoring)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(theme.textPrimary)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }

                if !coordinator.settings.outputMode.sendsToCall || coordinator.settings.enableMonitoring {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(
                            coordinator.settings.outputMode.sendsToCall
                                ? t("모니터링 스피커 / 헤드폰", "Monitor Speakers / Headphones")
                                : t("로컬 출력 스피커 / 헤드폰", "Local Speakers / Headphones")
                        )
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(theme.textPrimary)

                        Picker("Monitor Device", selection: Binding(
                            get: { coordinator.settings.selectedMonitorDeviceUID ?? "" },
                            set: { coordinator.settings.selectedMonitorDeviceUID = $0.isEmpty ? nil : $0 }
                        )) {
                            ForEach(coordinator.outputDevices) { device in
                                Text(device.displayLabel(lang: lang)).tag(device.uid)
                            }
                        }
                        .labelsHidden()
                    }
                }

                if coordinator.settings.outputMode == .callMixedWithMic {
                    Divider()

                    VStack(alignment: .leading, spacing: 8) {
                        Text(t("실제 마이크 입력 (루프 방지를 위해 가상 장치 제외)", "Physical Microphone Input (Virtual devices excluded)"))
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(theme.textPrimary)

                        Picker("Physical Mic", selection: Binding(
                            get: { coordinator.settings.selectedMicDeviceUID ?? "" },
                            set: { coordinator.settings.selectedMicDeviceUID = $0.isEmpty ? nil : $0 }
                        )) {
                            if coordinator.physicalInputDevices.isEmpty {
                                Text(t("사용 가능한 물리 마이크 없음", "No physical microphone available")).tag("")
                            }
                            ForEach(coordinator.physicalInputDevices) { device in
                                Text(device.displayLabel(lang: lang)).tag(device.uid)
                            }
                        }
                        .labelsHidden()

                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                Text(t("실제 마이크 음량", "Physical Mic Volume"))
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(theme.textPrimary)
                                Spacer()
                                Text("\(Int(round(coordinator.settings.micVolume * 100)))%")
                                    .font(.system(size: 12, weight: .bold).monospacedDigit())
                                    .foregroundStyle(theme.textPrimary)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(Capsule().fill(theme.controlFill))
                            }
                            Slider(value: $coordinator.settings.micVolume, in: 0.0...1.5)
                        }

                        HStack {
                            Button {
                                coordinator.toggleMicBridge()
                            } label: {
                                Label(
                                    coordinator.isMicBridgeRunning
                                        ? t("마이크 혼합 중지", "Stop Mic Mix")
                                        : t("마이크 혼합 시작", "Start Mic Mix"),
                                    systemImage: coordinator.isMicBridgeRunning ? "mic.slash.fill" : "mic.fill"
                                )
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(coordinator.isMicBridgeRunning ? .orange : .green)
                            .controlSize(.small)
                            .disabled(coordinator.feedbackGuard.isBlocked)

                            Spacer()

                            Text(permissionLabel)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(theme.textSecondary)
                        }
                    }
                }

                // High-contrast Signal Meters
                VStack(alignment: .leading, spacing: 7) {
                    signalMeterRow(title: t("TTS 신호", "TTS Level"), level: coordinator.ttsLevel, color: theme.accentBlue)
                    if coordinator.settings.outputMode == .callMixedWithMic {
                        signalMeterRow(title: t("마이크 신호", "Mic Level"), level: coordinator.micLevel, color: .green)
                    }
                }
                .padding(.top, 2)

                if let block = coordinator.feedbackGuard.blockingReason {
                    alertBox(text: block, isError: true)
                }

                ForEach(coordinator.feedbackGuard.warnings, id: \.self) { warning in
                    alertBox(text: warning, isError: false)
                }
            }
        }
    }

    private var permissionLabel: String {
        switch coordinator.microphonePermission {
        case .authorized: return t("마이크 권한 허용됨", "Mic permission granted")
        case .denied, .restricted: return t("마이크 권한 거부됨", "Mic permission denied")
        case .notDetermined: return t("마이크 권한 확인 전", "Mic permission not set")
        @unknown default: return t("마이크 권한 상태 미확인", "Mic permission unknown")
        }
    }

    private func signalMeterRow(title: String, level: Float, color: Color) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(theme.textPrimary)
                .frame(width: 68, alignment: .leading)

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(theme.meterTrack)
                    Capsule()
                        .fill(color)
                        .frame(width: max(0, geo.size.width * CGFloat(min(1.0, level))))
                        .animation(.linear(duration: 0.08), value: level)
                }
            }
            .frame(height: 7)
        }
    }

    private func alertBox(text: String, isError: Bool) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: isError ? "hand.raised.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(isError ? theme.dangerText : .orange)
            Text(text)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(theme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background((isError ? Color.red : Color.orange).opacity(theme.isLight ? 0.12 : 0.18))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder((isError ? Color.red : Color.orange).opacity(0.42), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}
