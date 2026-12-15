import AVFoundation
import MacTTSCore
import SwiftUI

struct AudioRoutingPanel: View {
    @ObservedObject var coordinator: TTSCoordinator
    @Binding var showSetupGuide: Bool

    var body: some View {
        AppleCard(title: "오디오 출력 및 통화 연결", systemImage: "phone.connection.fill", badgeColor: .teal) {
            VStack(alignment: .leading, spacing: 12) {
                Picker("출력 모드", selection: $coordinator.settings.outputMode) {
                    ForEach(OutputMode.allCases) { mode in
                        Text(mode.shortTitle).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .accessibilityLabel("출력 모드 선택")

                Text(coordinator.settings.outputMode.summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if coordinator.settings.outputMode.sendsToCall {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("통화 전달 출력 장치 (가상 마이크)")
                                .font(.system(size: 12.5, weight: .medium))
                            Spacer()
                            if !coordinator.hasVirtualAudioDevice {
                                Button("BlackHole 2ch 설치 안내") {
                                    showSetupGuide = true
                                }
                                .buttonStyle(.link)
                                .font(.caption)
                            }
                        }

                        Picker("통화 전달 출력 장치", selection: Binding(
                            get: { coordinator.settings.selectedVirtualDeviceUID ?? "" },
                            set: { coordinator.settings.selectedVirtualDeviceUID = $0.isEmpty ? nil : $0 }
                        )) {
                            if coordinator.virtualOutputDevices.isEmpty {
                                Text("가상 오디오 장치 없음 (설치 필요)").tag("")
                            }
                            ForEach(coordinator.outputDevices) { device in
                                Text(device.displayLabel).tag(device.uid)
                            }
                        }
                        .labelsHidden()
                        .accessibilityLabel("통화 전달용 가상 오디오 출력 장치")
                    }

                    Toggle("통화 전달 시 내게도 들려주기 (모니터링)", isOn: $coordinator.settings.enableMonitoring)
                        .font(.system(size: 12.5))
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .accessibilityLabel("통화 전달 시 로컬 스피커 모니터링 켜기")
                }

                if !coordinator.settings.outputMode.sendsToCall || coordinator.settings.enableMonitoring {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(coordinator.settings.outputMode.sendsToCall ? "모니터링 스피커 / 헤드폰" : "로컬 출력 스피커 / 헤드폰")
                            .font(.system(size: 12.5, weight: .medium))
                        Picker("모니터링 장치", selection: Binding(
                            get: { coordinator.settings.selectedMonitorDeviceUID ?? "" },
                            set: { coordinator.settings.selectedMonitorDeviceUID = $0.isEmpty ? nil : $0 }
                        )) {
                            ForEach(coordinator.outputDevices) { device in
                                Text(device.displayLabel).tag(device.uid)
                            }
                        }
                        .labelsHidden()
                        .accessibilityLabel("로컬 스피커 또는 헤드폰 출력 장치")
                    }
                }

                if coordinator.settings.outputMode == .callMixedWithMic {
                    Divider().opacity(0.5)

                    VStack(alignment: .leading, spacing: 8) {
                        Text("실제 마이크 입력 (루프 방지를 위해 가상 장치 제외)")
                            .font(.system(size: 12.5, weight: .medium))

                        Picker("실제 마이크", selection: Binding(
                            get: { coordinator.settings.selectedMicDeviceUID ?? "" },
                            set: { coordinator.settings.selectedMicDeviceUID = $0.isEmpty ? nil : $0 }
                        )) {
                            if coordinator.physicalInputDevices.isEmpty {
                                Text("사용 가능한 물리 마이크 없음").tag("")
                            }
                            ForEach(coordinator.physicalInputDevices) { device in
                                Text(device.displayLabel).tag(device.uid)
                            }
                        }
                        .labelsHidden()
                        .accessibilityLabel("혼합할 실제 마이크 장치 선택")

                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                Text("실제 마이크 음량")
                                    .font(.caption)
                                Spacer()
                                Text("\(Int(round(coordinator.settings.micVolume * 100)))%")
                                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1.5)
                                    .background(Capsule().fill(Color.primary.opacity(0.06)))
                            }
                            Slider(value: $coordinator.settings.micVolume, in: 0.0...1.5)
                                .accessibilityLabel("실제 마이크 혼합 음량")
                        }

                        HStack {
                            Button {
                                coordinator.toggleMicBridge()
                            } label: {
                                Label(
                                    coordinator.isMicBridgeRunning ? "마이크 혼합 중지" : "마이크 혼합 시작",
                                    systemImage: coordinator.isMicBridgeRunning ? "mic.slash.fill" : "mic.fill"
                                )
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(coordinator.isMicBridgeRunning ? .orange : .green)
                            .controlSize(.small)
                            .disabled(coordinator.feedbackGuard.isBlocked)

                            Spacer()

                            Text(permissionLabel)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                // Sleek Signal Meters
                VStack(alignment: .leading, spacing: 7) {
                    signalMeterRow(title: "TTS 신호", level: coordinator.ttsLevel, color: .accentColor)
                    if coordinator.settings.outputMode == .callMixedWithMic {
                        signalMeterRow(title: "마이크 신호", level: coordinator.micLevel, color: .green)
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
        case .authorized: return "마이크 권한 허용됨"
        case .denied, .restricted: return "마이크 권한 거부됨"
        case .notDetermined: return "마이크 권한 확인 전"
        @unknown default: return "마이크 권한 상태 미확인"
        }
    }

    private func signalMeterRow(title: String, level: Float, color: Color) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 64, alignment: .leading)

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.primary.opacity(0.08))
                    Capsule()
                        .fill(color.gradient)
                        .frame(width: max(0, geo.size.width * CGFloat(min(1.0, level))))
                        .animation(.linear(duration: 0.08), value: level)
                }
            }
            .frame(height: 6)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title) 레벨 \(Int(round(level * 100)))퍼센트")
    }

    private func alertBox(text: String, isError: Bool) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: isError ? "hand.raised.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(isError ? .red : .orange)
            Text(text)
                .font(.caption)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background((isError ? Color.red : Color.orange).opacity(0.1))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}
