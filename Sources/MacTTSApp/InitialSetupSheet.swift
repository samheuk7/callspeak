import AppKit
import AVFoundation
import MacTTSCore
import Speech
import SwiftUI

/// Embedded interactive permission & call setup card displayed directly at the top of the Settings tab.
/// Automatically shown on launch (via Settings tab) until initial setup is completed,
/// and stays accessible right inside Settings at any time without modal popups.
struct PermissionSetupCard: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var coordinator: TTSCoordinator
    var onOpenFullGuide: () -> Void
    var onCompleteAndGoSpeak: () -> Void

    private var theme: AppTheme { AppTheme(colorScheme: colorScheme) }
    private var lang: AppLanguage { coordinator.settings.appLanguage }

    private func t(_ ko: String, _ en: String) -> String {
        L10n.t(ko, en, lang: lang)
    }

    private var isSpeechGranted: Bool {
        coordinator.speechPermission == .authorized
    }

    private var isSystemAudioReady: Bool {
        coordinator.systemAudioSetupState.isReady
    }

    private var isMicGranted: Bool {
        coordinator.microphonePermission == .authorized
    }

    private var allReady: Bool {
        isSpeechGranted && isSystemAudioReady && isMicGranted
    }

    var body: some View {
        AppleCard(
            title: t("초기 권한 및 통화 세팅", "Permissions & Call Setup"),
            systemImage: "checklist",
            badgeColor: allReady ? Color(red: 0.09, green: 0.62, blue: 0.34) : theme.accentBlue,
            isExpanded: Binding(
                get: { coordinator.isSectionExpanded("settings.permissions") },
                set: { coordinator.setSectionExpanded("settings.permissions", $0) }
            ),
            trailing: {
                Button {
                    coordinator.refreshAllPermissions()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundStyle(theme.textPrimary)
                        .padding(5)
                        .background(Circle().fill(theme.controlFill))
                }
                .buttonStyle(.plain)
                .help(t("권한 상태 새로고침", "Refresh permission statuses"))
            }
        ) {
            VStack(alignment: .leading, spacing: 9) {
                Text(
                    allReady
                        ? t(
                            "모든 권한이 영구 적용되었습니다. 평상시에는 녹음하지 않으며, 버튼을 누르거나 전화 연결 시에만 동작합니다.",
                            "All permissions are permanently configured. No background recording when idle — activates only when you press a button or a call connects."
                        )
                        : t(
                            "처음 1회만 허용하면 영구 적용됩니다. 평상시 자동 녹음은 하지 않으며, 버튼을 누르거나 전화 연결 시에만 동작합니다.",
                            "Grant once to keep permanently enabled. Never records in the background — runs only on button press or when a call connects."
                        )
                )
                .font(.system(size: 11.5))
                .foregroundStyle(theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

                // 1. Speech Recognition (Required)
                setupStepRow(
                    stepNumber: "1",
                    title: t("음성 인식 권한 (필수)", "Speech Recognition (Required)"),
                    description: t(
                        "상대방 자막 및 맥북 말해서 텍스트 입력에 필요합니다.",
                        "Required for caller captions and MacBook voice-to-text."
                    ),
                    statusText: speechStatusText,
                    statusColor: speechStatusColor,
                    isDone: isSpeechGranted
                ) {
                    HStack(spacing: 6) {
                        if coordinator.speechPermission == .notDetermined {
                            primarySmallButton(t("권한 요청", "Request"), tint: theme.accentBlue) {
                                coordinator.requestSpeechRecognitionPermission()
                            }
                        }
                        if !isSpeechGranted {
                            secondarySmallButton(t("시스템 설정", "Settings")) {
                                openSettingsURL("x-apple.systempreferences:com.apple.preference.security?Privacy_SpeechRecognition")
                            }
                        }
                    }
                }

                // 2. System Audio Recording (Required for remote caller)
                setupStepRow(
                    stepNumber: "2",
                    title: t("시스템 오디오 녹음 (필수)", "System Audio Recording (Required)"),
                    description: t(
                        "FaceTime·iPhone 전화 상대방 음성만 캡처합니다(내 TTS 제외).",
                        "Captures caller voice from FaceTime / iPhone calls (excludes your TTS)."
                    ),
                    statusText: systemAudioStatusText,
                    statusColor: systemAudioStatusColor,
                    isDone: isSystemAudioReady
                ) {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 6) {
                            primarySmallButton(
                                coordinator.systemAudioSetupState == .checking
                                    ? t("요청 중…", "Checking…")
                                    : (isSystemAudioReady ? t("다시 확인", "Re-check") : t("권한 요청", "Request")),
                                tint: Color(red: 0.09, green: 0.62, blue: 0.34)
                            ) {
                                coordinator.requestSystemAudioCapturePermission()
                            }
                            .disabled(coordinator.systemAudioSetupState == .checking)

                            secondarySmallButton(t("시스템 설정", "Settings")) {
                                openSettingsURL("x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")
                            }
                        }

                        if case .failed(let reason) = coordinator.systemAudioSetupState {
                            Text(reason)
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(theme.dangerText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }

                // 3. Microphone (Voice-to-Text & Mic+TTS Mix)
                setupStepRow(
                    stepNumber: "3",
                    title: t("마이크 권한 (권장)", "Microphone (Recommended)"),
                    description: t(
                        "맥북에 말하면 자동으로 텍스트를 생성하거나 마이크 혼합 모드에 사용합니다.",
                        "Used to auto-generate text when speaking into your MacBook or in Mic+TTS mode."
                    ),
                    statusText: micStatusText,
                    statusColor: micStatusColor,
                    isDone: isMicGranted
                ) {
                    HStack(spacing: 6) {
                        if coordinator.microphonePermission == .notDetermined {
                            primarySmallButton(t("권한 요청", "Request"), tint: Color(red: 0.36, green: 0.34, blue: 0.88)) {
                                coordinator.requestMicrophonePermissionIfNeeded()
                            }
                        }
                        if !isMicGranted {
                            secondarySmallButton(t("시스템 설정", "Settings")) {
                                openSettingsURL("x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")
                            }
                        }
                    }
                }

                // 4. Virtual Call Mic (BlackHole 2ch)
                setupStepRow(
                    stepNumber: "4",
                    title: t("통화 가상 마이크 · 사운드 입력", "Virtual Call Mic & Sound Input"),
                    description: t(
                        "macOS 사운드 입력을 'BlackHole 2ch'로 두면 통화 연결 시 TTS 음성이 전달됩니다.",
                        "Set macOS Sound Input to 'BlackHole 2ch' to route TTS into your call."
                    ),
                    statusText: coordinator.hasVirtualAudioDevice
                        ? t("BlackHole 감지됨", "Ready")
                        : t("미설치", "Not Installed"),
                    statusColor: coordinator.hasVirtualAudioDevice
                        ? Color(red: 0.09, green: 0.62, blue: 0.34)
                        : .orange,
                    isDone: coordinator.hasVirtualAudioDevice
                ) {
                    HStack(spacing: 6) {
                        if coordinator.hasVirtualAudioDevice && !coordinator.settings.outputMode.sendsToCall {
                            primarySmallButton(t("통화 모드 전환", "Call Mode"), tint: theme.accentBlue) {
                                coordinator.settings.outputMode = .callTTSOnly
                            }
                        }
                        secondarySmallButton(t("사운드 설정", "Sound")) {
                            openSettingsURL("x-apple.systempreferences:com.apple.Sound-Settings.extension")
                        }
                        if !coordinator.hasVirtualAudioDevice {
                            secondarySmallButton(t("설치 안내", "Guide")) {
                                onOpenFullGuide()
                            }
                        }
                    }
                }

                // Primary CTA to complete setup and jump to Speak screen
                Button {
                    coordinator.completeInitialSetup()
                    coordinator.evaluateAutoSwitchState()
                    onCompleteAndGoSpeak()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: allReady ? "checkmark.circle.fill" : "arrow.right.circle.fill")
                            .font(.system(size: 13, weight: .bold))
                        Text(
                            coordinator.settings.hasCompletedInitialSetup
                                ? t("말하기 화면으로 돌아가기", "Back to Speak")
                                : (allReady ? t("세팅 완료 · 말하기 화면으로", "All Set · Go to Speak") : t("설정 저장 · 말하기 화면으로", "Save & Go to Speak"))
                        )
                        .font(.system(size: 12.5, weight: .bold))
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8.5)
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(allReady ? Color(red: 0.09, green: 0.62, blue: 0.34) : theme.accentBlue)
                    )
                }
                .buttonStyle(.plain)
                .padding(.top, 2)
            }
        }
        .onAppear {
            coordinator.refreshAllPermissions()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            coordinator.refreshAllPermissions()
        }
    }

    // MARK: - Status Helpers

    private var speechStatusText: String {
        switch coordinator.speechPermission {
        case .authorized: return t("허용됨", "Granted")
        case .denied: return t("거부됨", "Denied")
        case .restricted: return t("제한됨", "Restricted")
        case .notDetermined: return t("설정 필요", "Needed")
        @unknown default: return t("확인 필요", "Unknown")
        }
    }

    private var speechStatusColor: Color {
        switch coordinator.speechPermission {
        case .authorized: return Color(red: 0.09, green: 0.62, blue: 0.34)
        case .denied, .restricted: return theme.dangerText
        case .notDetermined: return .orange
        @unknown default: return .orange
        }
    }

    private var systemAudioStatusText: String {
        switch coordinator.systemAudioSetupState {
        case .notChecked: return t("확인 필요", "Needed")
        case .checking: return t("확인 중…", "Checking…")
        case .ready: return t("준비됨", "Ready")
        case .failed: return t("권한 필요", "Denied")
        }
    }

    private var systemAudioStatusColor: Color {
        switch coordinator.systemAudioSetupState {
        case .notChecked: return .orange
        case .checking: return theme.accentBlue
        case .ready: return Color(red: 0.09, green: 0.62, blue: 0.34)
        case .failed: return theme.dangerText
        }
    }

    private var micStatusText: String {
        switch coordinator.microphonePermission {
        case .authorized: return t("허용됨", "Granted")
        case .denied, .restricted: return t("거부됨", "Denied")
        case .notDetermined: return t("설정 필요", "Needed")
        @unknown default: return t("확인 필요", "Unknown")
        }
    }

    private var micStatusColor: Color {
        switch coordinator.microphonePermission {
        case .authorized: return Color(red: 0.09, green: 0.62, blue: 0.34)
        case .denied, .restricted: return theme.dangerText
        case .notDetermined: return .orange
        @unknown default: return .orange
        }
    }

    // MARK: - Subviews

    private func setupStepRow<Actions: View>(
        stepNumber: String,
        title: String,
        description: String,
        statusText: String,
        statusColor: Color,
        isDone: Bool,
        @ViewBuilder actions: () -> Actions
    ) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                ZStack {
                    Circle()
                        .fill(isDone ? Color(red: 0.09, green: 0.62, blue: 0.34) : theme.accentBlue)
                        .frame(width: 18, height: 18)
                    if isDone {
                        Image(systemName: "checkmark")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(.white)
                    } else {
                        Text(stepNumber)
                            .font(.system(size: 10.5, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                    }
                }

                Text(title)
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundStyle(theme.textPrimary)
                    .lineLimit(1)

                Spacer(minLength: 4)

                Text(statusText)
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(statusColor)
                    .padding(.horizontal, 6.5)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(statusColor.opacity(theme.isLight ? 0.12 : 0.20)))
            }

            Text(description)
                .font(.system(size: 11))
                .foregroundStyle(theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            actions()
        }
        .padding(9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(theme.editorBg)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(
                    isDone ? Color(red: 0.09, green: 0.62, blue: 0.34).opacity(0.35) : theme.border,
                    lineWidth: 1
                )
        )
    }

    private func primarySmallButton(_ title: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 9)
                .padding(.vertical, 4.5)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(tint))
        }
        .buttonStyle(.plain)
    }

    private func secondarySmallButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(theme.textPrimary)
                .padding(.horizontal, 8.5)
                .padding(.vertical, 4.5)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(theme.controlFill))
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(theme.strongBorder, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private func openSettingsURL(_ raw: String) {
        if let url = URL(string: raw) {
            NSWorkspace.shared.open(url)
        }
    }
}
