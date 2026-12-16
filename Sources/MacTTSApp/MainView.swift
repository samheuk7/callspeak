import AppKit
import AVFoundation
import MacTTSCore
import SwiftUI

struct MainView: View {
    @Environment(\.colorScheme) private var colorScheme

    @ObservedObject var coordinator: TTSCoordinator
    @Binding var showSetupGuide: Bool
    @Binding var activeTab: AppTab

    @State private var showAddPhraseSheet = false
    @State private var draftPhraseText = ""
    @State private var didEnsureComfortableWindowSize = false
    @State private var hostWindow: NSWindow?
    @State private var measuredSettingsHeight: CGFloat = 620
    @State private var measuredTranscriptHeight: CGFloat = 620
    @State private var savedSpeakWindowHeight: CGFloat = 620
    @FocusState private var isEditorFocused: Bool

    private var theme: AppTheme {
        AppTheme(colorScheme: colorScheme)
    }

    private var lang: AppLanguage {
        coordinator.settings.appLanguage
    }

    private func t(_ ko: String, _ en: String) -> String {
        L10n.t(ko, en, lang: lang)
    }

    var body: some View {
        VStack(spacing: 0) {
            statusHeaderBar

            Divider()

            // Single unified 390x640 window — switches cleanly between 말하기 / 전화 / 기록 / 설정
            Group {
                switch activeTab {
                case .speak:
                    leftWorkspaceColumn
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(theme.windowBg)

                case .dial:
                    QuickDialView(coordinator: coordinator) {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            activeTab = .speak
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                case .transcript:
                    CallTranscriptView(coordinator: coordinator, onMeasuredHeightChanged: { h in
                        measuredTranscriptHeight = h
                        if activeTab == .transcript {
                            applyAdaptiveWindowHeight(for: .transcript, animated: true)
                        }
                    })
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                case .settings:
                    settingsTabContent
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .foregroundStyle(theme.textPrimary)
        .frame(
            minWidth: 320,
            idealWidth: 348,
            maxWidth: .infinity,
            minHeight: 240,
            idealHeight: 620,
            maxHeight: .infinity
        )
        .background(WindowAccessor { window in
            if hostWindow !== window {
                hostWindow = window
            }
            AppWindowController.shared.attach(window: window) { [weak coordinator] in
                coordinator?.settings.keepRunningInBackground ?? true
            }
            if !didEnsureComfortableWindowSize {
                didEnsureComfortableWindowSize = true
                let targetW: CGFloat = 348
                let minH: CGFloat = 620
                var frame = window.frame
                var changed = false
                if frame.size.width > 365 || frame.size.width < 320 {
                    frame.size.width = targetW
                    changed = true
                }
                if frame.size.height < minH {
                    frame.origin.y -= (minH - frame.size.height)
                    frame.size.height = minH
                    changed = true
                }
                if changed {
                    window.setFrame(frame, display: true, animate: false)
                }
                savedSpeakWindowHeight = max(minH, window.frame.size.height)
            }
        })
        .onChange(of: activeTab) { newTab in
            if newTab == .settings || newTab == .transcript {
                if let win = hostWindow, win.frame.size.height >= 520 {
                    savedSpeakWindowHeight = win.frame.size.height
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                applyAdaptiveWindowHeight(for: newTab, animated: true)
            }
        }
        .onChange(of: coordinator.settings.collapsedSections) { _ in
            if activeTab == .settings || activeTab == .transcript {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
                    applyAdaptiveWindowHeight(for: activeTab, animated: true)
                }
            }
        }
        .sheet(isPresented: $showAddPhraseSheet) {
            QuickPhraseEditorSheet(
                existing: nil,
                initialText: draftPhraseText,
                lang: lang,
                onSave: { title, text, slot in
                    coordinator.addQuickPhrase(title: title, text: text, shortcutSlot: slot)
                }
            )
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    coordinator.refreshAudioDevices(isSystemTopologyEvent: false)
                    coordinator.refreshVoices()
                } label: {
                    Label(t("새로고침", "Refresh"), systemImage: "arrow.clockwise")
                }
                .help(t("음성 및 오디오 장치 새로고침 (⌘R)", "Refresh voices and audio devices (⌘R)"))
                .accessibilityLabel(t("음성 및 오디오 장치 새로고침", "Refresh voices and audio devices"))

                Button {
                    showSetupGuide = true
                } label: {
                    Label(t("안내", "Guide"), systemImage: "questionmark.circle")
                }
                .help(t("한국어 음성 추가, BlackHole 2ch 설치, 통화 앱별 연결 안내 (⌘⇧/)", "Setup & call app connection guide (⌘⇧/)"))
                .accessibilityLabel(t("설치 및 통화 앱 연결 안내 열기", "Open setup and call guide"))
            }
        }
    }

    // MARK: - Top 4-Tab Switcher + Live Status Row

    private var statusHeaderBar: some View {
        VStack(spacing: 5) {
            // Row 1: 3 Compact Tabs (말하기 · 기록 · 설정)
            HStack(spacing: 5) {
                topTabChip(
                    title: t("말하기", "Speak"),
                    systemImage: "text.bubble.fill",
                    accent: theme.accentBlue,
                    selected: activeTab == .speak,
                    helpText: t("문장 입력 및 음성 읽기 화면", "Text-to-speech composer")
                ) {
                    activeTab = .speak
                }

                topTabChip(
                    title: coordinator.sessionTranscript.isEmpty
                        ? t("기록", "Log")
                        : "\(t("기록", "Log")) \(coordinator.sessionTranscript.count)",
                    systemImage: "doc.text.fill",
                    accent: theme.accentBlue,
                    selected: activeTab == .transcript,
                    helpText: t("통화 내용 기록 보기 및 .txt 저장 (⌘S)", "View and save call transcript (⌘S)")
                ) {
                    activeTab = .transcript
                }

                topTabChip(
                    title: t("설정", "Settings"),
                    systemImage: "slider.horizontal.3",
                    accent: theme.accentBlue,
                    selected: activeTab == .settings,
                    helpText: t("음성 · 오디오 · 글씨 크기 · 언어 설정 (⌘,)", "Voice, audio, text size & language settings (⌘,)")
                ) {
                    activeTab = .settings
                }
            }

            Divider().opacity(0.6)

            // Row 2: Live Playback Status & Connection Pill
            HStack(spacing: 6) {
                HStack(spacing: 6) {
                    if coordinator.status.isSpeaking {
                        LiveWaveformBars(level: coordinator.ttsLevel, active: true, tint: statusColor)
                    } else {
                        Image(systemName: statusIconName)
                            .font(.system(size: 13.5, weight: .bold))
                            .foregroundStyle(statusColor)
                    }
                    Text(coordinator.status.label(lang: lang))
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(theme.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .frame(minWidth: 0, alignment: .leading)
                .layoutPriority(-1)
                .accessibilityElement(children: .combine)
                .accessibilityLabel("현재 재생 상태: \(coordinator.status.label)")

                Spacer(minLength: 4)

                // Smart Auto-Switch Pill (Idle Mic→Text ↔ Active Call Auto-Switch)
                Button {
                    if coordinator.autoSwitchState == .waitingForPermissions {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            activeTab = .settings
                        }
                    } else {
                        coordinator.toggleAutoSwitch()
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: autoSwitchIconName)
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(autoSwitchColor)
                        Text(coordinator.autoSwitchState.shortLabel(lang: lang))
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundStyle(theme.textPrimary)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 7.5)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(autoSwitchColor.opacity(theme.isLight ? 0.12 : 0.20)))
                    .overlay(Capsule().strokeBorder(autoSwitchColor.opacity(0.45), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .help(t(
                    "통화 자동 전환: 평상시에는 마이크 녹음 없이 대기하며, 전화 수신·발신 시에만 통화 모드와 상대방 실시간 자막으로 자동 전환됩니다 (⌘⇧A)",
                    "Auto Call Switch: stays silent when idle (no background recording) and automatically enables call TTS + live caller captions only when a call connects (⌘⇧A)"
                ))

                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        activeTab = (activeTab == .settings) ? .speak : .settings
                    }
                } label: {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(connectionDotColor)
                            .frame(width: 7.5, height: 7.5)
                        Text(compactConnectionLabel)
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(theme.textPrimary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4.5)
                    .background(
                        Capsule()
                            .fill(activeTab == .settings ? theme.accentBlue.opacity(0.18) : theme.controlFill)
                    )
                    .overlay(
                        Capsule()
                            .strokeBorder(
                                activeTab == .settings ? theme.accentBlue.opacity(0.55) : theme.strongBorder,
                                lineWidth: 1
                            )
                    )
                }
                .buttonStyle(.plain)
                .help("\(coordinator.connectionStatusTitle) — 클릭하여 오디오 설정으로 이동 (⌘,)")
            }
            .frame(height: 22)
        }
        .padding(.horizontal, 5)
        .padding(.vertical, 5)
        .background(theme.barBg)
    }

    private func topTabChip(
        title: String,
        systemImage: String,
        accent: Color,
        selected: Bool,
        helpText: String,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            withAnimation(.easeInOut(duration: 0.15)) {
                action()
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: systemImage)
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(selected ? Color.white : accent)
                Text(title)
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(selected ? Color.white : theme.textPrimary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6.5)
            .padding(.horizontal, 4)
            .background(
                RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                    .fill(selected ? accent : theme.controlFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                    .strokeBorder(selected ? accent : theme.strongBorder, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .help(helpText)
    }

    private var autoSwitchIconName: String {
        switch coordinator.autoSwitchState {
        case .off: return "bolt.slash.fill"
        case .idleDictation: return "phone.badge.waveform"
        case .inCall: return "phone.connection.fill"
        case .waitingForPermissions: return "exclamationmark.shield.fill"
        }
    }

    private var autoSwitchColor: Color {
        switch coordinator.autoSwitchState {
        case .off: return theme.textMuted
        case .idleDictation: return Color(red: 0.36, green: 0.34, blue: 0.88)
        case .inCall: return Color(red: 0.09, green: 0.62, blue: 0.34)
        case .waitingForPermissions: return .orange
        }
    }

    private var compactConnectionLabel: String {
        switch coordinator.settings.outputMode {
        case .localPreview:
            return t("미리듣기", "Preview")
        case .callTTSOnly:
            if coordinator.selectedVirtualDevice != nil {
                return t("통화 연결", "Call Out")
            }
            return t("장치 필요", "No Mic")
        case .callMixedWithMic:
            if coordinator.selectedVirtualDevice != nil {
                return t("혼합 연결", "Mix Out")
            }
            return t("혼합 필요", "Mix")
        }
    }

    // MARK: - Tab 1: Speak Workspace

    private static let speakSectionKeys = ["speak.composer", "speak.captions", "speak.controls", "speak.queue"]
    private static let settingsSectionKeys = [
        "settings.permissions",
        "settings.captions",
        "settings.display",
        "settings.voice",
        "settings.audio",
        "settings.phrases",
        "settings.support"
    ]

    private var leftWorkspaceColumn: some View {
        let composerExpanded = coordinator.isSectionExpanded("speak.composer")
        let captionsExpanded = coordinator.isSectionExpanded("speak.captions")
        return VStack(alignment: .leading, spacing: 6) {
            LiveCaptionCard(coordinator: coordinator)
                .frame(maxHeight: captionsExpanded ? .infinity : nil)
                .layoutPriority(captionsExpanded ? 1 : 0)

            composerCard
                .frame(maxHeight: composerExpanded ? .infinity : nil)
                .layoutPriority(composerExpanded ? 1 : 0)

            if !coordinator.quickPhrases.isEmpty {
                quickPhraseStrip
            }

            primaryControlsCard

            QueuePanel(coordinator: coordinator)

            if !composerExpanded && !captionsExpanded {
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 6)
    }

    private var composerCard: some View {
        let editorSize = CGFloat(coordinator.settings.textSize.editorFontSize)
        let uiDelta = CGFloat(coordinator.settings.textSize.uiDelta)
        let isExpanded = coordinator.isSectionExpanded("speak.composer")

        return VStack(alignment: .leading, spacing: isExpanded ? 6 : 0) {
            HStack(spacing: 5) {
                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        coordinator.toggleSection("speak.composer")
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(theme.textSecondary)
                            .frame(width: 10)

                        Text(t("읽을 문장", "Text to Speak"))
                            .font(.system(size: 13 + uiDelta * 0.3, weight: .bold))
                            .foregroundStyle(theme.textPrimary)

                        let charCount = coordinator.inputText.count
                        let chunkCount = TextChunker.split(coordinator.inputText).count
                        Text(
                            chunkCount > 1
                                ? t("\(charCount)자 · \(chunkCount)구간", "\(charCount)c · \(chunkCount)p")
                                : t("\(charCount)자", "\(charCount)c")
                        )
                        .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(theme.textPrimary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill(theme.controlFill))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Spacer(minLength: 4)

                HStack(spacing: 2) {
                    Button {
                        coordinator.settings.textSize = coordinator.settings.textSize.stepped(by: -1)
                    } label: {
                        Text(t("가-", "A-"))
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundStyle(coordinator.settings.textSize == .small ? theme.textDisabled : theme.textPrimary)
                            .padding(.horizontal, 5.5)
                            .padding(.vertical, 2.5)
                    }
                    .buttonStyle(.plain)
                    .disabled(coordinator.settings.textSize == .small)
                    .help(t("글씨 작게 (⌘-)", "Smaller text (⌘-)"))

                    Divider().frame(height: 10)

                    Button {
                        coordinator.settings.textSize = coordinator.settings.textSize.stepped(by: 1)
                    } label: {
                        Text(t("가+", "A+"))
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(coordinator.settings.textSize == .extraLarge ? theme.textDisabled : theme.textPrimary)
                            .padding(.horizontal, 5.5)
                            .padding(.vertical, 2.5)
                    }
                    .buttonStyle(.plain)
                    .disabled(coordinator.settings.textSize == .extraLarge)
                    .help(t("글씨 크게 (⌘+)", "Larger text (⌘+)"))
                }
                .background(Capsule().fill(theme.controlFill))
                .overlay(Capsule().strokeBorder(theme.strongBorder, lineWidth: 1))
            }

            if isExpanded {

            HStack(spacing: 4) {
                let isDictating = coordinator.dictationStatus.isActive
                Button {
                    coordinator.toggleMicDictation()
                } label: {
                    HStack(spacing: 3.5) {
                        if coordinator.dictationStatus.isListening {
                            LiveWaveformBars(
                                level: coordinator.dictationLevel,
                                active: true,
                                tint: .white
                            )
                            .scaleEffect(0.68)
                            .frame(width: 16, height: 12)
                        } else {
                            Image(systemName: isDictating ? "stop.fill" : "mic.fill")
                                .font(.system(size: 10.5, weight: .bold))
                        }
                        Text(isDictating ? t("중지", "Stop") : t("말해서 입력", "Dictate"))
                            .font(.system(size: 11, weight: .bold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 7.5)
                    .padding(.vertical, 4)
                    .background(
                        Capsule()
                            .fill(isDictating ? Color(red: 0.88, green: 0.22, blue: 0.22) : Color(red: 0.36, green: 0.34, blue: 0.88))
                    )
                }
                .buttonStyle(.plain)
                .help(t("맥북 마이크에 말하면 실시간으로 텍스트가 입력됩니다 (⌘M)", "Speak into your MacBook microphone to generate text in real time (⌘M)"))
                .accessibilityLabel(t("맥북 마이크로 말해서 텍스트 입력", "Voice dictation into text editor"))

                composerActionButton(title: t("붙여넣기", "Paste"), systemImage: "doc.on.clipboard", disabled: false) {
                    if let pasted = NSPasteboard.general.string(forType: .string) {
                        coordinator.inputText = pasted
                    }
                }
                .accessibilityLabel(t("클립보드 텍스트 붙여 넣기", "Paste from clipboard"))

                let inputEmpty = TextChunker.normalize(coordinator.inputText).isEmpty
                composerActionButton(title: t("저장", "Save"), systemImage: "star.fill", disabled: inputEmpty) {
                    draftPhraseText = coordinator.inputText
                    showAddPhraseSheet = true
                }
                .disabled(inputEmpty)
                .accessibilityLabel(t("현재 문장을 자주 쓰는 문장으로 저장", "Save as quick phrase"))

                Spacer(minLength: 2)

                composerActionButton(title: t("지우기", "Clear"), systemImage: "xmark", disabled: coordinator.inputText.isEmpty) {
                    coordinator.clearInputText()
                }
                .disabled(coordinator.inputText.isEmpty)
                .accessibilityLabel(t("입력 텍스트 모두 지우기", "Clear text"))
            }

            if case .permissionRequired(let msg) = coordinator.dictationStatus {
                HStack(spacing: 6) {
                    Image(systemName: "lock.shield.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.orange)
                    Text(msg)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(theme.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    Button(t("권한 세팅", "Setup")) {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            activeTab = .settings
                        }
                    }
                    .controlSize(.mini)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(Color.orange.opacity(theme.isLight ? 0.12 : 0.18))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.orange.opacity(0.42), lineWidth: 1)
                )
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            } else if case .error(let msg) = coordinator.dictationStatus {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(theme.dangerText)
                    Text(msg)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(theme.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.red.opacity(theme.isLight ? 0.10 : 0.18))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.red.opacity(0.38), lineWidth: 1)
                )
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }

            ZStack(alignment: .topLeading) {
                TextEditor(text: $coordinator.inputText)
                    .focused($isEditorFocused)
                    .font(.system(size: editorSize, weight: .regular))
                    .foregroundStyle(theme.textPrimary)
                    .lineSpacing(4)
                    .scrollContentBackground(.hidden)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 7)
                    .background(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(theme.editorBg)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(
                                coordinator.dictationStatus.isActive
                                    ? Color(red: 0.88, green: 0.22, blue: 0.22)
                                    : (isEditorFocused ? theme.accentBlue : theme.strongBorder),
                                lineWidth: (coordinator.dictationStatus.isActive || isEditorFocused) ? 2 : 1
                            )
                    )
                    .accessibilityLabel("음성으로 읽을 한국어 또는 영어 문장 입력 영역")

                if coordinator.inputText.isEmpty {
                    Text(
                        coordinator.dictationStatus.isActive
                            ? t("맥북에 말씀하시면 실시간으로 텍스트가 입력됩니다…", "Speak into your MacBook to generate text in real time…")
                            : t("한국어 또는 영어 문장을 입력하거나 '말해서 입력(⌘M)'을 누르세요.\n(입력 문장은 저장·전송되지 않습니다)", "Type, paste, or click 'Dictate (⌘M)' to speak into your MacBook.\n(Typed text is never stored or uploaded.)")
                    )
                    .font(.system(size: max(13.5, editorSize - 1.5), weight: .medium))
                    .lineSpacing(3.5)
                    .foregroundStyle(coordinator.dictationStatus.isActive ? Color(red: 0.84, green: 0.22, blue: 0.22) : theme.textMuted)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 9)
                    .allowsHitTesting(false)
                }
            }
            .frame(minHeight: 82, maxHeight: .infinity)
            .clipped()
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
                .strokeBorder(theme.border, lineWidth: 1)
        )
    }

    private func composerActionButton(
        title: String,
        systemImage: String,
        disabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 3) {
                Image(systemName: systemImage)
                    .font(.system(size: 10.5, weight: .semibold))
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(disabled ? theme.textDisabled : theme.textPrimary)
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(Capsule().fill(disabled ? theme.controlFillDisabled : theme.controlFill))
            .overlay(Capsule().strokeBorder(disabled ? theme.border : theme.strongBorder, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private var quickPhraseStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(coordinator.quickPhrases) { phrase in
                    Button {
                        coordinator.speakTextImmediately(phrase.text)
                    } label: {
                        HStack(spacing: 6) {
                            if let slot = phrase.shortcutSlot {
                                Text("⌘\(slot)")
                                    .font(.system(size: 11, weight: .bold, design: .rounded))
                                    .foregroundStyle(theme.accentBlue)
                            }
                            Text(phrase.title)
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(theme.textPrimary)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6.5)
                        .background(
                            Capsule()
                                .fill(theme.cardBg)
                                .shadow(color: .black.opacity(theme.isLight ? 0.05 : 0.2), radius: 3, x: 0, y: 1)
                        )
                        .overlay(
                            Capsule()
                                .strokeBorder(theme.strongBorder, lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                    .help("클릭하여 즉시 읽기: \(phrase.text)")
                }
            }
            .padding(.vertical, 1)
        }
    }

    private var primaryControlsCard: some View {
        let isCallMode = coordinator.settings.outputMode.sendsToCall
        let isEmpty = TextChunker.normalize(coordinator.inputText).isEmpty
        let isExpanded = coordinator.isSectionExpanded("speak.controls")

        return VStack(alignment: .leading, spacing: isExpanded ? 6 : 0) {
            // Compact collapsible header (shows quick Speak + Dial pills even when collapsed)
            HStack(spacing: 5) {
                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        coordinator.toggleSection("speak.controls")
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(theme.textSecondary)
                            .frame(width: 10)
                        Text(t("재생 · 통화 컨트롤", "Speak & Call Controls"))
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(theme.textPrimary)
                        Spacer(minLength: 4)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if !isExpanded {
                    Button {
                        coordinator.speakInputImmediately()
                    } label: {
                        Text(isCallMode ? t("통화로 읽기", "Speak") : t("읽기", "Speak"))
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3.5)
                            .background(Capsule().fill(isEmpty ? theme.accentBlue.opacity(0.45) : theme.accentBlue))
                    }
                    .buttonStyle(.plain)
                    .disabled(isEmpty)

                    Button {
                        withAnimation(.easeInOut(duration: 0.15)) {
                            activeTab = .dial
                        }
                    } label: {
                        Text(t("전화 걸기", "Dial"))
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3.5)
                            .background(Capsule().fill(Color(red: 0.10, green: 0.64, blue: 0.28)))
                    }
                    .buttonStyle(.plain)
                }
            }

            if isExpanded {
                // 2-column primary row: [ 통화로 읽기 ⌘↩ ] | [ 전화 걸기 ⌘D ]
                HStack(spacing: 6) {
                    Button {
                        coordinator.speakInputImmediately()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: isCallMode ? "phone.arrow.up.right.fill" : "play.fill")
                                .font(.system(size: 12, weight: .bold))
                            Text(isCallMode ? t("통화로 읽기", "Speak") : t("읽기 시작", "Speak"))
                                .font(.system(size: 12.5, weight: .bold))
                                .lineLimit(1)
                            KeycapBadge(label: "⌘↩", onAccent: true)
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8.5)
                        .background(
                            RoundedRectangle(cornerRadius: 9.5, style: .continuous)
                                .fill(
                                    isEmpty
                                        ? AnyShapeStyle(Color(red: 0.0, green: 0.42, blue: 0.88).opacity(0.52))
                                        : AnyShapeStyle(
                                            LinearGradient(
                                                colors: isCallMode
                                                    ? [Color(red: 0.0, green: 0.42, blue: 0.94), Color(red: 0.0, green: 0.56, blue: 0.70)]
                                                    : [Color(red: 0.0, green: 0.42, blue: 0.92), Color(red: 0.05, green: 0.50, blue: 0.98)],
                                                startPoint: .topLeading,
                                                endPoint: .bottomTrailing
                                            )
                                        )
                                )
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(isEmpty)

                    Button {
                        withAnimation(.easeInOut(duration: 0.15)) {
                            activeTab = .dial
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "phone.fill")
                                .font(.system(size: 12, weight: .bold))
                            Text(t("전화 걸기", "Dial"))
                                .font(.system(size: 12.5, weight: .bold))
                                .lineLimit(1)
                            KeycapBadge(label: "⌘D", onAccent: true)
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8.5)
                        .background(
                            RoundedRectangle(cornerRadius: 9.5, style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: [Color(red: 0.10, green: 0.66, blue: 0.28), Color(red: 0.08, green: 0.56, blue: 0.24)],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                        )
                    }
                    .buttonStyle(.plain)
                    .help(t("iPhone 연동 전화 걸기 화면으로 전환 (⌘D)", "Switch to iPhone Dial screen (⌘D)"))
                }

                HStack(spacing: 6) {
                    secondaryActionButton(
                        title: t("내 스피커 미리 듣기", "Local Preview"),
                        systemImage: "headphones",
                        shortcut: "⌘⌥↩",
                        disabled: isEmpty
                    ) {
                        coordinator.previewInputLocally()
                    }

                    secondaryActionButton(
                        title: t("대기열 추가", "Add to Queue"),
                        systemImage: "text.badge.plus",
                        shortcut: "⌘⇧↩",
                        disabled: isEmpty
                    ) {
                        coordinator.enqueueInput()
                    }
                }

                HStack(spacing: 5) {
                    transportButton(
                        title: coordinator.status.isPaused ? t("이어 읽기", "Resume") : t("일시 정지", "Pause"),
                        systemImage: coordinator.status.isPaused ? "play.fill" : "pause.fill",
                        isDanger: false,
                        disabled: !coordinator.status.isSpeaking && !coordinator.status.isPaused
                    ) {
                        coordinator.togglePauseResume()
                    }

                    transportButton(
                        title: t("정지", "Stop"),
                        systemImage: "stop.fill",
                        isDanger: true,
                        disabled: !coordinator.status.isActive
                    ) {
                        coordinator.stopSpeakingKeepQueue()
                    }

                    transportButton(
                        title: t("전체 취소", "Cancel All"),
                        systemImage: "xmark.circle.fill",
                        isDanger: true,
                        disabled: !coordinator.status.isActive && coordinator.queue.isEmpty
                    ) {
                        coordinator.cancelAllAndClearQueue()
                    }
                }

                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(theme.meterTrack)
                        Capsule()
                            .fill(
                                LinearGradient(
                                    colors: [Color(red: 0.0, green: 0.48, blue: 1.0), Color(red: 0.0, green: 0.74, blue: 0.52)],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            .frame(width: max(0, geo.size.width * CGFloat(min(1.0, coordinator.ttsLevel))))
                            .animation(.linear(duration: 0.08), value: coordinator.ttsLevel)
                    }
                }
                .frame(height: 4.5)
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
                .strokeBorder(theme.border, lineWidth: 1)
        )
    }

    private func secondaryActionButton(
        title: String,
        systemImage: String,
        shortcut: String,
        disabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: systemImage)
                    .font(.system(size: 12.5, weight: .semibold))
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(disabled ? theme.textDisabled : theme.textPrimary)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 7)
            .padding(.vertical, 6.5)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(disabled ? theme.controlFillDisabled : theme.controlFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(disabled ? theme.border : theme.strongBorder, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .help("단축키 \(shortcut)")
    }

    private func transportButton(
        title: String,
        systemImage: String,
        isDanger: Bool,
        disabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: systemImage)
                    .font(.system(size: 12, weight: .bold))
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
            }
            .foregroundStyle(disabled ? theme.textDisabled : (isDanger ? theme.dangerText : theme.textPrimary))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6.5)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(
                        disabled
                            ? theme.controlFillDisabled
                            : (isDanger ? Color.red.opacity(theme.isLight ? 0.12 : 0.20) : theme.controlFill)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(
                        disabled
                            ? theme.border
                            : (isDanger ? Color.red.opacity(0.40) : theme.strongBorder),
                        lineWidth: 1
                    )
            )
        }
        .buttonStyle(.plain)
        .disabled(disabled)
    }

    // MARK: - Tab 4: Settings View (Compact Collapsible Cards)

    private var settingsTabContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 6) {
                    Text(t("원하는 설정만 펼쳐서 관리하세요", "Expand only the settings you need"))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(theme.textSecondary)
                    Spacer()
                    Button(t("모두 펼치기", "Expand All")) {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            coordinator.setSectionsExpanded(Self.settingsSectionKeys, expanded: true)
                        }
                    }
                    .font(.system(size: 10.5, weight: .semibold))
                    .buttonStyle(.plain)
                    .foregroundStyle(theme.accentBlue)

                    Text("·").foregroundStyle(theme.textMuted)

                    Button(t("모두 접기", "Collapse All")) {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            coordinator.setSectionsExpanded(Self.settingsSectionKeys, expanded: false)
                        }
                    }
                    .font(.system(size: 10.5, weight: .semibold))
                    .buttonStyle(.plain)
                    .foregroundStyle(theme.textSecondary)
                }
                .padding(.horizontal, 2)

                PermissionSetupCard(
                    coordinator: coordinator,
                    onOpenFullGuide: { showSetupGuide = true },
                    onCompleteAndGoSpeak: {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            activeTab = .speak
                        }
                    }
                )
                LiveCaptionSettingsCard(coordinator: coordinator)
                displaySettingsCard
                voiceSettingsCard
                AudioRoutingPanel(coordinator: coordinator, showSetupGuide: $showSetupGuide)
                QuickPhrasesPanel(
                    coordinator: coordinator,
                    onSaveCurrentInput: {
                        draftPhraseText = coordinator.inputText
                        showAddPhraseSheet = true
                    }
                )
                SupportDeveloperCard(coordinator: coordinator)

                HStack {
                    Spacer()
                    Text(t("CallSpeak · 개발자 김태범 (All Rights Reserved)", "CallSpeak · Developer TaeBeom Kim (All Rights Reserved)"))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(theme.textMuted)
                    Spacer()
                }
                .padding(.top, 2)
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 6)
            .background(
                GeometryReader { geo in
                    Color.clear
                        .preference(key: AdaptiveHeightPreferenceKey.self, value: geo.size.height)
                }
            )
        }
        .onPreferenceChange(AdaptiveHeightPreferenceKey.self) { height in
            guard height > 20 else { return }
            if abs(measuredSettingsHeight - height) > 4 {
                measuredSettingsHeight = height
                if activeTab == .settings {
                    applyAdaptiveWindowHeight(for: .settings, animated: true)
                }
            }
        }
        .background(theme.windowBg)
    }

    private func applyAdaptiveWindowHeight(for tab: AppTab, animated: Bool) {
        guard let window = hostWindow else { return }
        // Titlebar + statusHeaderBar chrome overhead (~104pt)
        let chromeOverhead: CGFloat = 104
        let targetHeight: CGFloat

        switch tab {
        case .settings:
            targetHeight = min(660, max(260, measuredSettingsHeight + chromeOverhead))
        case .transcript:
            targetHeight = min(660, max(250, measuredTranscriptHeight + chromeOverhead))
        case .speak, .dial:
            targetHeight = max(620, savedSpeakWindowHeight)
        }

        let currentHeight = window.frame.size.height
        guard abs(currentHeight - targetHeight) > 8 else { return }

        var frame = window.frame
        frame.origin.y += (currentHeight - targetHeight)
        frame.size.height = targetHeight
        window.setFrame(frame, display: true, animate: animated)
    }

    private var displaySettingsCard: some View {
        AppleCard(
            title: t("화면 · 언어 · 글씨 크기", "Display, Language & Text Size"),
            systemImage: "textformat.size",
            badgeColor: .indigo,
            isExpanded: Binding(
                get: { coordinator.isSectionExpanded("settings.display") },
                set: { coordinator.setSectionExpanded("settings.display", $0) }
            )
        ) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(t("앱 언어 (Language)", "App Language"))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(theme.textPrimary)
                    Spacer()
                }

                Picker("App Language", selection: $coordinator.settings.appLanguage) {
                    ForEach(AppLanguage.allCases) { option in
                        Text(option.title).tag(option)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                Divider()

                HStack {
                    Text(t("입력창 글씨 크기", "Editor Text Size"))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(theme.textPrimary)
                    Spacer()
                    Text("\(Int(coordinator.settings.textSize.editorFontSize))pt · \(coordinator.settings.textSize.title(lang: lang))")
                        .font(.system(size: 12, weight: .bold).monospacedDigit())
                        .foregroundStyle(theme.textPrimary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2.5)
                        .background(Capsule().fill(theme.controlFill))
                }

                Picker("글씨 크기", selection: $coordinator.settings.textSize) {
                    ForEach(AppTextSize.allCases) { size in
                        Text(size.title(lang: lang)).tag(size)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                Text(t("단축키 ⌘+ / ⌘- / ⌘0 또는 입력창 위 '가-' / '가+' 버튼으로도 바로 조절할 수 있습니다.", "Use ⌘+ / ⌘- / ⌘0 or the A- / A+ buttons above the editor."))
                    .font(.system(size: 12))
                    .foregroundStyle(theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var voiceSettingsCard: some View {
        AppleCard(
            title: t("음성 및 읽기 설정", "Voice & Speech"),
            systemImage: "person.wave.2.fill",
            badgeColor: .blue,
            isExpanded: Binding(
                get: { coordinator.isSectionExpanded("settings.voice") },
                set: { coordinator.setSectionExpanded("settings.voice", $0) }
            )
        ) {
            VStack(alignment: .leading, spacing: 12) {
                Picker("언어 필터", selection: $coordinator.settings.voiceFilter) {
                    ForEach(VoiceLanguageFilter.allCases) { filter in
                        Text(filter.title(lang: lang)).tag(filter)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                Picker("설치된 음성", selection: Binding(
                    get: { coordinator.settings.selectedVoiceIdentifier ?? "" },
                    set: { coordinator.settings.selectedVoiceIdentifier = $0.isEmpty ? nil : $0 }
                )) {
                    if coordinator.filteredVoices.isEmpty {
                        Text(t("표시할 설치된 음성이 없습니다", "No installed voices")).tag("")
                    } else {
                        ForEach(coordinator.filteredVoices) { voice in
                            Text(voice.displayTitle(lang: lang)).tag(voice.id)
                        }
                    }
                }

                Toggle(t("특수효과(Novelty) 음성 포함", "Include Novelty voices"), isOn: $coordinator.settings.showNoveltyVoices)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(theme.textPrimary)
                    .toggleStyle(.switch)
                    .controlSize(.small)

                koreanVoiceBanner

                Divider()

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(t("읽기 속도", "Speech Rate"))
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(theme.textPrimary)
                        Spacer()
                        Text(String(format: "%.2fx", normalizedSpeedMultiplier(coordinator.settings.rate)))
                            .font(.system(size: 12, weight: .bold).monospacedDigit())
                            .foregroundStyle(theme.textPrimary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2.5)
                            .background(Capsule().fill(theme.controlFill))
                    }
                    Slider(value: $coordinator.settings.rate, in: 0.25...0.72)
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(t("TTS 음량", "TTS Volume"))
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(theme.textPrimary)
                        Spacer()
                        Text("\(Int(round(coordinator.settings.ttsVolume * 100)))%")
                            .font(.system(size: 12, weight: .bold).monospacedDigit())
                            .foregroundStyle(theme.textPrimary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2.5)
                            .background(Capsule().fill(theme.controlFill))
                    }
                    Slider(value: $coordinator.settings.ttsVolume, in: 0.0...1.0)
                }
            }
        }
    }

    private var koreanVoiceBanner: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Image(systemName: koreanBannerIcon)
                    .foregroundStyle(koreanBannerColor)
                Text(coordinator.koreanVoiceAvailability.title(lang: lang))
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundStyle(theme.textPrimary)
            }
            Text(coordinator.koreanVoiceAvailability.detail(lang: lang))
                .font(.system(size: 12))
                .foregroundStyle(theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            if case .highQualityInstalled = coordinator.koreanVoiceAvailability {
                EmptyView()
            } else {
                Button(t("macOS 음성 추가 방법 보기", "How to add macOS voices")) {
                    showSetupGuide = true
                }
                .buttonStyle(.link)
                .font(.system(size: 12, weight: .semibold))
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(koreanBannerColor.opacity(theme.isLight ? 0.11 : 0.18))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(koreanBannerColor.opacity(0.38), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    // MARK: - Helpers

    private var statusIconName: String {
        switch coordinator.status {
        case .idle: return "waveform.circle.fill"
        case .preparing: return "hourglass.circle.fill"
        case .speaking: return "speaker.wave.3.fill"
        case .paused: return "pause.circle.fill"
        case .completed: return "checkmark.circle.fill"
        case .deviceInterrupted: return "exclamationmark.triangle.fill"
        case .error: return "xmark.octagon.fill"
        }
    }

    private var statusColor: Color {
        switch coordinator.status {
        case .idle: return theme.accentBlue
        case .preparing: return .blue
        case .speaking: return .green
        case .paused: return .orange
        case .completed: return .teal
        case .deviceInterrupted: return .orange
        case .error: return theme.dangerText
        }
    }

    private var connectionDotColor: Color {
        if coordinator.feedbackGuard.isBlocked {
            return .red
        }
        if !coordinator.feedbackGuard.warnings.isEmpty {
            return .orange
        }
        if coordinator.settings.outputMode.sendsToCall {
            return coordinator.hasVirtualAudioDevice ? .green : .red
        }
        return .green
    }

    private var koreanBannerIcon: String {
        switch coordinator.koreanVoiceAvailability {
        case .missing: return "exclamationmark.triangle.fill"
        case .compactOnly: return "info.circle.fill"
        case .highQualityInstalled: return "checkmark.seal.fill"
        }
    }

    private var koreanBannerColor: Color {
        switch coordinator.koreanVoiceAvailability {
        case .missing: return .red
        case .compactOnly: return .blue
        case .highQualityInstalled: return .green
        }
    }

    private func normalizedSpeedMultiplier(_ avRate: Float) -> Float {
        avRate / max(0.01, AVSpeechUtteranceDefaultSpeechRate)
    }
}

private struct WindowAccessor: NSViewRepresentable {
    let onResolve: (NSWindow) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            if let window = view.window {
                onResolve(window)
            }
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async {
            if let window = nsView.window {
                onResolve(window)
            }
        }
    }
}
