import AppKit
import MacTTSCore
import SwiftUI

/// Compact real-time incoming caller caption card embedded directly above the Speak composer.
struct LiveCaptionCard: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var coordinator: TTSCoordinator

    private var theme: AppTheme { AppTheme(colorScheme: colorScheme) }
    private var lang: AppLanguage { coordinator.settings.appLanguage }

    private func t(_ ko: String, _ en: String) -> String {
        L10n.t(ko, en, lang: lang)
    }

    private var captionFontSize: CGFloat {
        min(20, max(13, CGFloat(coordinator.settings.textSize.editorFontSize) - 1.5))
    }

    private var isActive: Bool {
        coordinator.captionStatus.isActive
    }

    private var isExpanded: Bool {
        coordinator.isSectionExpanded("speak.captions")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: isExpanded ? 5 : 0) {
            // Header Row: Clickable title to collapse/expand + Language Pill + Start/Stop Button
            HStack(spacing: 5) {
                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        coordinator.toggleSection("speak.captions")
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(theme.textSecondary)
                            .frame(width: 10)

                        ZStack {
                            if coordinator.captionStatus.isListening {
                                LiveWaveformBars(
                                    level: coordinator.incomingAudioLevel,
                                    active: true,
                                    tint: Color(red: 0.10, green: 0.68, blue: 0.32)
                                )
                            } else {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                                        .fill(isActive ? Color.orange : Color(red: 0.08, green: 0.62, blue: 0.36))
                                        .frame(width: 19, height: 19)
                                    Image(systemName: "captions.bubble.fill")
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundStyle(.white)
                                }
                            }
                        }
                        .frame(width: 22, height: 20)

                        VStack(alignment: .leading, spacing: 0.5) {
                            Text(t("상대방 실시간 자막", "Live Caller Captions"))
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(theme.textPrimary)
                                .lineLimit(1)
                            Text(captionSubtitleText)
                                .font(.system(size: 10, weight: isActive ? .semibold : .regular))
                                .foregroundStyle(isActive ? Color(red: 0.09, green: 0.60, blue: 0.30) : theme.textSecondary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                // Quick Language Switch Pill (한국어 / EN)
                Button {
                    coordinator.settings.captionLanguage =
                        (coordinator.settings.captionLanguage == .korean) ? .english : .korean
                } label: {
                    Text(coordinator.settings.captionLanguage.shortTag)
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(theme.textPrimary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3.5)
                        .background(Capsule().fill(theme.controlFill))
                        .overlay(Capsule().strokeBorder(theme.strongBorder, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .help(t("인식 언어 전환 (한국어 ↔ 영어)", "Switch caption language (KO ↔ EN)"))

                // Start / Stop Listening Toggle Button
                Button {
                    coordinator.toggleLiveCaptions()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: isActive ? "stop.fill" : "ear.badge.waveform")
                            .font(.system(size: 11, weight: .bold))
                        Text(isActive ? t("중지", "Stop") : t("듣기 시작", "Listen"))
                            .font(.system(size: 11.5, weight: .bold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4.5)
                    .background(
                        Capsule()
                            .fill(isActive ? Color(red: 0.85, green: 0.22, blue: 0.20) : Color(red: 0.09, green: 0.62, blue: 0.34))
                    )
                }
                .buttonStyle(.plain)
                .help(t("상대방 음성 실시간 자막 시작/중지 (⌘L)", "Start/stop live caller captions (⌘L)"))
            }

            if isExpanded {
                // Permission or Error Alert Banner
                if case .permissionRequired(let msg) = coordinator.captionStatus {
                    permissionBanner(message: msg, isSpeech: msg.contains("음성 인식") || msg.lowercased().contains("speech"))
                } else if case .error(let msg) = coordinator.captionStatus {
                    errorBanner(message: msg)
                }

                // Privacy notice: on Macs without on-device recognition (Intel Macs), audio goes to Apple's servers.
                if SpeechRecognitionPrivacy.usesAppleServer(for: coordinator.settings.captionLanguage) {
                    HStack(alignment: .top, spacing: 5) {
                        Image(systemName: "icloud")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(theme.textSecondary)
                        Text(t(
                            "이 Mac에서는 상대방 음성이 Apple 음성 인식 서버로 전송되어 글자로 바뀝니다.",
                            "On this Mac, the caller's voice is sent to Apple's speech recognition servers to make captions."
                        ))
                        .font(.system(size: 10, weight: .regular))
                        .foregroundStyle(theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                }

                // Stable Fixed-Height Live Captions Scroll Area
                // Never expands or collapses as text streams in, so surrounding cards and the window stay rock-steady.
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(coordinator.recentRemoteCaptions) { entry in
                                Text(entry.text)
                                    .font(.system(size: max(12, captionFontSize - 1.5), weight: .regular))
                                    .foregroundStyle(theme.textSecondary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .textSelection(.enabled)
                                    .id(entry.id)
                            }

                            if !coordinator.liveCaptionText.isEmpty {
                                HStack(alignment: .firstTextBaseline, spacing: 5) {
                                    Circle()
                                        .fill(Color(red: 0.10, green: 0.68, blue: 0.32))
                                        .frame(width: 6, height: 6)
                                    Text(coordinator.liveCaptionText)
                                        .font(.system(size: captionFontSize, weight: .semibold))
                                        .foregroundStyle(theme.textPrimary)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .textSelection(.enabled)
                                }
                                .id("live-partial-anchor")
                            } else if coordinator.recentRemoteCaptions.isEmpty {
                                Text(
                                    isActive
                                        ? t(
                                            "상대방이 말하면 이곳에 실시간으로 텍스트가 표시됩니다…",
                                            "Caller's speech will appear here in real time…"
                                        )
                                        : t(
                                            "전화 통화 중 '듣기 시작(⌘L)'을 누르면 상대방 음성이 실시간 텍스트로 표시됩니다.",
                                            "Press 'Listen (⌘L)' during a call to transcribe the other party's voice in real time."
                                        )
                                )
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(theme.textMuted)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .id("live-partial-anchor")
                            }
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 5)
                    }
                    .frame(minHeight: 56, maxHeight: .infinity)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(theme.editorBg)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(
                                isActive ? Color(red: 0.10, green: 0.66, blue: 0.34).opacity(0.55) : theme.border,
                                lineWidth: isActive ? 1.5 : 1
                            )
                    )
                    .onChange(of: coordinator.liveCaptionText) { _ in
                        proxy.scrollTo("live-partial-anchor", anchor: .bottom)
                    }
                    .onChange(of: coordinator.recentRemoteCaptions.count) { _ in
                        if let last = coordinator.recentRemoteCaptions.last {
                            proxy.scrollTo(last.id, anchor: .bottom)
                        }
                    }
                }

                // Non-blocking hint when System Audio Capture receives pure silence (often macOS TCC permission)
                if isActive && coordinator.showCaptionSilenceHint {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(.orange)
                        Text(
                            t(
                                "통화 소리가 감지되지 않습니다. '화면 및 시스템 오디오 녹음' 권한을 확인해 주세요.",
                                "No call audio detected. Check 'Screen & System Audio Recording' permission."
                            )
                        )
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(theme.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 4)
                        Button(t("권한 열기", "Settings")) {
                            openSystemAudioPrivacySettings()
                        }
                        .controlSize(.mini)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Color.orange.opacity(theme.isLight ? 0.12 : 0.18))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color.orange.opacity(0.42), lineWidth: 1)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
            }
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(theme.cardBg)
                .shadow(color: .black.opacity(theme.isLight ? 0.05 : 0.22), radius: 4, x: 0, y: 1.5)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(
                    isActive ? Color(red: 0.10, green: 0.66, blue: 0.34).opacity(0.45) : theme.border,
                    lineWidth: 1
                )
        )
    }

    private var captionSubtitleText: String {
        if let activeCall = coordinator.detectedActiveCall {
            return t(
                "\(activeCall.appName) 통화 자동 감지 · 실시간 자막 중",
                "\(activeCall.appName) call detected · Live captions"
            )
        }
        if isActive {
            return coordinator.settings.captionAudioSource == .systemAudio
                ? t("통화 소리 자동 인식 중", "Listening to call audio")
                : (coordinator.selectedCaptionInputDevice?.name ?? t("입력 장치 인식 중", "Listening to input"))
        }
        return t("대기 중 · ⌘L 또는 전화 연결 시 자동 시작", "Standby · ⌘L or auto-starts on call")
    }

    private func permissionBanner(message: String, isSpeech: Bool) -> some View {
        HStack(alignment: .top, spacing: 7) {
            Image(systemName: "lock.shield.fill")
                .font(.system(size: 12))
                .foregroundStyle(.orange)
            Text(message)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(theme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button(t("설정 열기", "Open")) {
                if isSpeech {
                    openSpeechPrivacySettings()
                } else {
                    openSystemAudioPrivacySettings()
                }
            }
            .controlSize(.mini)
        }
        .padding(8)
        .background(Color.orange.opacity(theme.isLight ? 0.12 : 0.18))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.orange.opacity(0.45), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func errorBanner(message: String) -> some View {
        HStack(alignment: .top, spacing: 7) {
            Image(systemName: "exclamationmark.octagon.fill")
                .font(.system(size: 12))
                .foregroundStyle(theme.dangerText)
            Text(message)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(theme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.red.opacity(theme.isLight ? 0.10 : 0.18))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.red.opacity(0.40), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func openSpeechPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_SpeechRecognition") {
            NSWorkspace.shared.open(url)
        }
    }

    private func openSystemAudioPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }
}

/// Settings panel card for configuring live caller speech recognition (STT).
struct LiveCaptionSettingsCard: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var coordinator: TTSCoordinator

    private var theme: AppTheme { AppTheme(colorScheme: colorScheme) }
    private var lang: AppLanguage { coordinator.settings.appLanguage }

    private func t(_ ko: String, _ en: String) -> String {
        L10n.t(ko, en, lang: lang)
    }

    var body: some View {
        AppleCard(
            title: t("상대방 음성 실시간 자막 (STT)", "Live Caller Captions (STT)"),
            systemImage: "captions.bubble.fill",
            badgeColor: Color(red: 0.09, green: 0.62, blue: 0.34),
            isExpanded: Binding(
                get: { coordinator.isSectionExpanded("settings.captions") },
                set: { coordinator.setSectionExpanded("settings.captions", $0) }
            )
        ) {
            VStack(alignment: .leading, spacing: 11) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(t("인식 언어", "Recognition Language"))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(theme.textPrimary)

                    Picker("Caption Language", selection: $coordinator.settings.captionLanguage) {
                        ForEach(CaptionLanguage.allCases) { option in
                            Text(option.title(lang: lang)).tag(option)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }

                VStack(alignment: .leading, spacing: 5) {
                    Text(t("상대방 소리 캡처 방식", "Incoming Audio Source"))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(theme.textPrimary)

                    Picker("Caption Source", selection: $coordinator.settings.captionAudioSource) {
                        ForEach(CaptionAudioSource.allCases) { source in
                            Text(source.title(lang: lang)).tag(source)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()

                    Text(coordinator.settings.captionAudioSource.summary(lang: lang))
                        .font(.system(size: 12))
                        .foregroundStyle(theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if coordinator.settings.captionAudioSource == .inputDevice {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(t("자막 인식 입력 장치", "Caption Input Device"))
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(theme.textPrimary)

                        Picker("Caption Input", selection: Binding(
                            get: { coordinator.settings.selectedCaptionInputUID ?? coordinator.selectedCaptionInputDevice?.uid ?? "" },
                            set: { coordinator.settings.selectedCaptionInputUID = $0.isEmpty ? nil : $0 }
                        )) {
                            if coordinator.allInputDevices.isEmpty {
                                Text(t("사용 가능한 입력 장치 없음", "No input device available")).tag("")
                            }
                            ForEach(coordinator.allInputDevices) { device in
                                Text(device.displayLabel(lang: lang)).tag(device.uid)
                            }
                        }
                        .labelsHidden()
                    }
                }

                Toggle(
                    t("전화 수신·발신 시 자동 자막 전환 (평상시 녹음 안 함)", "Auto-start captions on calls (no idle recording)"),
                    isOn: Binding(
                        get: { coordinator.settings.autoSwitchEnabled },
                        set: { newValue in
                            if newValue != coordinator.settings.autoSwitchEnabled {
                                coordinator.toggleAutoSwitch()
                            }
                        }
                    )
                )
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(theme.textPrimary)
                .toggleStyle(.switch)
                .controlSize(.small)

                Toggle(
                    t("전화 걸기 시 상대방 실시간 자막 자동 시작", "Auto-start live captions when dialing"),
                    isOn: $coordinator.settings.autoStartCaptionsOnDial
                )
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(theme.textPrimary)
                .toggleStyle(.switch)
                .controlSize(.small)

                Divider()

                Toggle(
                    t("창 닫아도 백그라운드(메뉴바)에서 계속 대기", "Keep running in menu bar when window closes"),
                    isOn: $coordinator.settings.keepRunningInBackground
                )
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(theme.textPrimary)
                .toggleStyle(.switch)
                .controlSize(.small)

                Toggle(
                    t("전화 오면 CallSpeak 창 자동으로 맨 앞에 띄우기", "Auto pop up window on incoming call"),
                    isOn: $coordinator.settings.autoPopupWindowOnCall
                )
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(theme.textPrimary)
                .toggleStyle(.switch)
                .controlSize(.small)

                // Live incoming audio meter
                HStack(spacing: 8) {
                    Text(t("상대방 신호", "Caller Level"))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(theme.textPrimary)
                        .frame(width: 68, alignment: .leading)

                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(theme.meterTrack)
                            Capsule()
                                .fill(Color(red: 0.10, green: 0.68, blue: 0.34))
                                .frame(width: max(0, geo.size.width * CGFloat(min(1.0, coordinator.incomingAudioLevel))))
                                .animation(.linear(duration: 0.08), value: coordinator.incomingAudioLevel)
                        }
                    }
                    .frame(height: 7)
                }
            }
        }
    }
}
