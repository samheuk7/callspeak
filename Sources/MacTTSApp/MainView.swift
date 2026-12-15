import AppKit
import AVFoundation
import MacTTSCore
import SwiftUI

struct MainView: View {
    @Environment(\.colorScheme) private var colorScheme

    @ObservedObject var coordinator: TTSCoordinator
    @Binding var showSetupGuide: Bool
    @Binding var showSettings: Bool
    @Binding var showDialSheet: Bool
    @Binding var showTranscriptSheet: Bool

    @State private var showAddPhraseSheet = false
    @State private var draftPhraseText = ""
    @State private var hostWindow: NSWindow?
    @State private var didApplyInitialCompactWidth = false
    @FocusState private var isEditorFocused: Bool

    private let compactMinWidth: CGFloat = 340
    private let settingsPanelWidth: CGFloat = 380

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

            HStack(spacing: 0) {
                leftWorkspaceColumn
                    .frame(minWidth: compactMinWidth, maxWidth: .infinity, maxHeight: .infinity)
                    .background(theme.windowBg)

                if showSettings {
                    Divider()

                    settingsInspectorPane
                        .frame(width: settingsPanelWidth)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
        }
        .foregroundStyle(theme.textPrimary)
        .frame(minWidth: showSettings ? compactMinWidth + settingsPanelWidth : compactMinWidth, minHeight: 540)
        .background(WindowAccessor { window in
            if hostWindow !== window {
                hostWindow = window
            }
            if !didApplyInitialCompactWidth && !showSettings {
                didApplyInitialCompactWidth = true
                if window.frame.size.width > 430 {
                    var f = window.frame
                    f.size.width = 390
                    window.setFrame(f, display: true, animate: false)
                }
            }
        })
        .onChange(of: showSettings) { expanded in
            adjustWindowWidth(expanded: expanded)
        }
        .sheet(isPresented: $showAddPhraseSheet) {
            QuickPhraseEditorSheet(
                existing: nil,
                initialText: draftPhraseText,
                onSave: { title, text, slot in
                    coordinator.addQuickPhrase(title: title, text: text, shortcutSlot: slot)
                }
            )
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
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

    // MARK: - Window Resize Sync

    private func adjustWindowWidth(expanded: Bool) {
        guard let window = hostWindow ?? NSApp.keyWindow else { return }
        var frame = window.frame
        let delta = expanded ? settingsPanelWidth : -settingsPanelWidth
        var newWidth = max(compactMinWidth, frame.size.width + delta)
        if let screenFrame = window.screen?.visibleFrame {
            newWidth = min(newWidth, screenFrame.width)
            if frame.origin.x + newWidth > screenFrame.maxX {
                frame.origin.x = max(screenFrame.minX, screenFrame.maxX - newWidth)
            }
        }
        frame.size.width = newWidth
        window.setFrame(frame, display: true, animate: true)
    }

    // MARK: - High-Contrast Top Action Strip + Status Bar (No >> Overflow)

    private var statusHeaderBar: some View {
        VStack(spacing: 8) {
            // Row 1: 4-button Direct Action Strip (전화 · 기록 · 새로고침 · 설정)
            HStack(spacing: 6) {
                topActionChip(
                    title: t("전화", "Dial"),
                    systemImage: "phone.fill",
                    accent: Color(red: 0.12, green: 0.66, blue: 0.28),
                    highlighted: false,
                    helpText: t("iPhone 연동 전화 걸기 (⌘D)", "Dial via iPhone Continuity (⌘D)")
                ) {
                    showDialSheet = true
                }

                topActionChip(
                    title: coordinator.sessionTranscript.isEmpty
                        ? t("기록", "Log")
                        : "\(t("기록", "Log")) \(coordinator.sessionTranscript.count)",
                    systemImage: "doc.text.fill",
                    accent: theme.accentBlue,
                    highlighted: !coordinator.sessionTranscript.isEmpty,
                    helpText: t("통화 내용 텍스트 저장 (⌘S)", "Save call transcript as text (⌘S)")
                ) {
                    showTranscriptSheet = true
                }

                topActionChip(
                    title: t("새로고침", "Refresh"),
                    systemImage: "arrow.clockwise",
                    accent: theme.textPrimary,
                    highlighted: false,
                    helpText: t("음성 및 오디오 장치 새로고침 (⌘R)", "Refresh voices and audio devices (⌘R)")
                ) {
                    coordinator.refreshAudioDevices(isSystemTopologyEvent: false)
                    coordinator.refreshVoices()
                }

                topActionChip(
                    title: t("설정", "Settings"),
                    systemImage: showSettings ? "sidebar.right" : "slider.horizontal.3",
                    accent: theme.accentBlue,
                    highlighted: showSettings,
                    helpText: t("설정 패널 펼치기/접기 (⌘,)", "Toggle Settings panel (⌘,)")
                ) {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) {
                        showSettings.toggle()
                    }
                }
            }

            Divider().opacity(0.6)

            // Row 2: Status & Audio Connection Row
            HStack(spacing: 8) {
                HStack(spacing: 7) {
                    if coordinator.status.isSpeaking {
                        LiveWaveformBars(level: coordinator.ttsLevel, active: true, tint: statusColor)
                    } else {
                        Image(systemName: statusIconName)
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(statusColor)
                    }
                    Text(coordinator.status.label)
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundStyle(theme.textPrimary)
                        .lineLimit(1)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("현재 재생 상태: \(coordinator.status.label)")

                Spacer(minLength: 6)

                Button {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) {
                        showSettings.toggle()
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
                        Image(systemName: showSettings ? "chevron.right" : "chevron.left")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(theme.textSecondary)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4.5)
                    .background(
                        Capsule()
                            .fill(showSettings ? theme.accentBlue.opacity(0.18) : theme.controlFill)
                    )
                    .overlay(
                        Capsule()
                            .strokeBorder(
                                showSettings ? theme.accentBlue.opacity(0.55) : theme.strongBorder,
                                lineWidth: 1
                            )
                    )
                }
                .buttonStyle(.plain)
                .help("\(coordinator.connectionStatusTitle) — 클릭하여 설정 펼치기/접기 (⌘,)")
                .accessibilityElement(children: .combine)
                .accessibilityLabel("오디오 연결 상태: \(coordinator.connectionStatusTitle). 설정 패널 전환")
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 9)
        .padding(.bottom, 9)
        .background(theme.barBg)
    }

    private func topActionChip(
        title: String,
        systemImage: String,
        accent: Color,
        highlighted: Bool,
        helpText: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: systemImage)
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(highlighted ? Color.white : accent)
                Text(title)
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(highlighted ? Color.white : theme.textPrimary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .padding(.horizontal, 4)
            .background(
                RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                    .fill(highlighted ? accent : theme.controlFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                    .strokeBorder(highlighted ? accent : theme.strongBorder, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .help(helpText)
    }

    private var compactConnectionLabel: String {
        switch coordinator.settings.outputMode {
        case .localPreview:
            return t("미리 듣기", "Preview")
        case .callTTSOnly:
            if let dev = coordinator.selectedVirtualDevice {
                return "\(t("통화", "Call")) · \(dev.name)"
            }
            return t("가상 장치 필요", "No Virtual Mic")
        case .callMixedWithMic:
            if let dev = coordinator.selectedVirtualDevice {
                return "\(t("혼합", "Mix")) · \(dev.name)"
            }
            return t("마이크 혼합", "Mic + TTS")
        }
    }

    // MARK: - Main Workspace (Compact Messenger Column)

    private var leftWorkspaceColumn: some View {
        VStack(alignment: .leading, spacing: 10) {
            composerCard

            if !coordinator.quickPhrases.isEmpty {
                quickPhraseStrip
            }

            primaryControlsCard

            QueuePanel(coordinator: coordinator)
        }
        .padding(12)
    }

    private var composerCard: some View {
        let editorSize = CGFloat(coordinator.settings.textSize.editorFontSize)
        let uiDelta = CGFloat(coordinator.settings.textSize.uiDelta)

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(t("읽을 문장", "Text to Speak"))
                    .font(.system(size: 13.5 + uiDelta * 0.4, weight: .bold))
                    .foregroundStyle(theme.textPrimary)

                let charCount = coordinator.inputText.count
                let chunkCount = TextChunker.split(coordinator.inputText).count
                Text(
                    chunkCount > 1
                        ? t("\(charCount)자 · \(chunkCount)구간", "\(charCount) chars · \(chunkCount) parts")
                        : t("\(charCount)자", "\(charCount) chars")
                )
                    .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(theme.textPrimary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(theme.controlFill))

                Spacer()

                // Quick inline font-size stepper (가- / 가+ or A- / A+)
                HStack(spacing: 2) {
                    Button {
                        coordinator.settings.textSize = coordinator.settings.textSize.stepped(by: -1)
                    } label: {
                        Text(t("가-", "A-"))
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(coordinator.settings.textSize == .small ? theme.textDisabled : theme.textPrimary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3.5)
                    }
                    .buttonStyle(.plain)
                    .disabled(coordinator.settings.textSize == .small)
                    .help(t("글씨 작게 (⌘-)", "Smaller text (⌘-)"))

                    Divider().frame(height: 11)

                    Button {
                        coordinator.settings.textSize = coordinator.settings.textSize.stepped(by: 1)
                    } label: {
                        Text(t("가+", "A+"))
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(coordinator.settings.textSize == .extraLarge ? theme.textDisabled : theme.textPrimary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3.5)
                    }
                    .buttonStyle(.plain)
                    .disabled(coordinator.settings.textSize == .extraLarge)
                    .help(t("글씨 크게 (⌘+)", "Larger text (⌘+)"))
                }
                .background(Capsule().fill(theme.controlFill))
                .overlay(Capsule().strokeBorder(theme.strongBorder, lineWidth: 1))
            }

            HStack(spacing: 6) {
                composerActionButton(title: t("붙여 넣기", "Paste"), systemImage: "doc.on.clipboard", disabled: false) {
                    if let pasted = NSPasteboard.general.string(forType: .string) {
                        coordinator.inputText = pasted
                    }
                }
                .accessibilityLabel(t("클립보드 텍스트 붙여 넣기", "Paste from clipboard"))

                let inputEmpty = TextChunker.normalize(coordinator.inputText).isEmpty
                composerActionButton(title: t("문장 저장", "Save Phrase"), systemImage: "star.fill", disabled: inputEmpty) {
                    draftPhraseText = coordinator.inputText
                    showAddPhraseSheet = true
                }
                .disabled(inputEmpty)
                .accessibilityLabel(t("현재 문장을 자주 쓰는 문장으로 저장", "Save as quick phrase"))

                Spacer()

                composerActionButton(title: t("지우기", "Clear"), systemImage: "xmark", disabled: coordinator.inputText.isEmpty) {
                    coordinator.inputText = ""
                }
                .disabled(coordinator.inputText.isEmpty)
                .accessibilityLabel(t("입력 텍스트 모두 지우기", "Clear text"))
            }

            ZStack(alignment: .topLeading) {
                TextEditor(text: $coordinator.inputText)
                    .focused($isEditorFocused)
                    .font(.system(size: editorSize, weight: .regular))
                    .foregroundStyle(theme.textPrimary)
                    .lineSpacing(4)
                    .scrollContentBackground(.hidden)
                    .padding(10)
                    .background(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(theme.editorBg)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(
                                isEditorFocused ? theme.accentBlue : theme.strongBorder,
                                lineWidth: isEditorFocused ? 2 : 1
                            )
                    )
                    .accessibilityLabel("음성으로 읽을 한국어 또는 영어 문장 입력 영역")
                    .accessibilityHint("문장을 입력하거나 붙여 넣은 뒤 Command+Return으로 읽기를 시작할 수 있습니다.")

                if coordinator.inputText.isEmpty {
                    Text(t("한국어 또는 영어 문장을 입력하세요.\n(입력 문장은 저장·전송되지 않습니다)", "Type or paste Korean or English text here.\n(Typed text is never stored or uploaded.)"))
                        .font(.system(size: max(13.5, editorSize - 1.5), weight: .medium))
                        .lineSpacing(3.5)
                        .foregroundStyle(theme.textMuted)
                        .padding(.horizontal, 15)
                        .padding(.vertical, 12)
                        .allowsHitTesting(false)
                }
            }
            .frame(minHeight: 160, maxHeight: .infinity)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(theme.cardBg)
                .shadow(color: .black.opacity(theme.isLight ? 0.06 : 0.25), radius: 6, x: 0, y: 2)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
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
            HStack(spacing: 4) {
                Image(systemName: systemImage)
                    .font(.system(size: 11.5, weight: .semibold))
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
            }
            .foregroundStyle(disabled ? theme.textDisabled : theme.textPrimary)
            .padding(.horizontal, 9)
            .padding(.vertical, 4.5)
            .background(Capsule().fill(disabled ? theme.controlFillDisabled : theme.controlFill))
            .overlay(Capsule().strokeBorder(disabled ? theme.border : theme.strongBorder, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    /// 1-click saved quick phrases strip right in the main view for rapid live-call replies.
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

        return VStack(alignment: .leading, spacing: 8) {
            // Full-width messenger-style primary Send/Speak button
            Button {
                coordinator.speakInputImmediately()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: isCallMode ? "phone.arrow.up.right.fill" : "play.fill")
                        .font(.system(size: 14, weight: .bold))
                    Text(isCallMode ? t("통화로 읽기", "Speak to Call") : t("읽기 시작", "Speak"))
                        .font(.system(size: 14.5, weight: .bold))
                    KeycapBadge(label: "⌘↩", onAccent: true)
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10.5)
                .background(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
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
            .accessibilityLabel(isCallMode ? "통화로 즉시 읽기" : "읽기 시작")

            // Compact 2-up secondary buttons
            HStack(spacing: 8) {
                secondaryActionButton(
                    title: t("내 스피커 미리 듣기", "Local Preview"),
                    systemImage: "headphones",
                    shortcut: "⌘⌥↩",
                    disabled: isEmpty
                ) {
                    coordinator.previewInputLocally()
                }
                .accessibilityLabel(t("내 스피커로 미리 듣기", "Preview on local speaker"))

                secondaryActionButton(
                    title: t("대기열 추가", "Add to Queue"),
                    systemImage: "text.badge.plus",
                    shortcut: "⌘⇧↩",
                    disabled: isEmpty
                ) {
                    coordinator.enqueueInput()
                }
                .accessibilityLabel(t("재생 대기열에 문장 추가", "Add text to queue"))
            }

            HStack(spacing: 7) {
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

            // High-visibility real-time signal bar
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
            .frame(height: 5.5)
            .padding(.top, 2)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(theme.cardBg)
                .shadow(color: .black.opacity(theme.isLight ? 0.06 : 0.25), radius: 6, x: 0, y: 2)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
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
            .padding(.horizontal, 8)
            .padding(.vertical, 8.5)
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
            .padding(.vertical, 8)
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

    // MARK: - Expandable Settings Inspector Pane

    private var settingsInspectorPane: some View {
        VStack(spacing: 0) {
            HStack {
                HStack(spacing: 7) {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(theme.accentBlue)
                    Text("설정")
                        .font(.system(size: 14.5, weight: .bold))
                        .foregroundStyle(theme.textPrimary)
                }
                Spacer()
                Button {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) {
                        showSettings = false
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text("접기")
                            .font(.system(size: 12, weight: .semibold))
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10.5, weight: .bold))
                    }
                    .foregroundStyle(theme.textPrimary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(theme.controlFill))
                    .overlay(Capsule().strokeBorder(theme.strongBorder, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .help("설정 패널 접기 (⌘,)")
                .accessibilityLabel("설정 패널 접기")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 11)
            .background(theme.barBg)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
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

                    HStack {
                        Spacer()
                        Text("CallSpeak · 개발자 김태범 (All Rights Reserved)")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(theme.textMuted)
                        Spacer()
                    }
                    .padding(.top, 4)
                }
                .padding(16)
            }
        }
        .background(theme.windowBg)
    }

    // MARK: - Display & Text Size Settings Card

    private var displaySettingsCard: some View {
        AppleCard(title: t("화면 · 언어 · 글씨 크기", "Display, Language & Text Size"), systemImage: "textformat.size", badgeColor: .indigo) {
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
                .accessibilityLabel("앱 언어 선택")

                Divider()

                HStack {
                    Text(t("입력창 글씨 크기", "Editor Text Size"))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(theme.textPrimary)
                    Spacer()
                    Text("\(Int(coordinator.settings.textSize.editorFontSize))pt · \(coordinator.settings.textSize.title)")
                        .font(.system(size: 12, weight: .bold).monospacedDigit())
                        .foregroundStyle(theme.textPrimary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2.5)
                        .background(Capsule().fill(theme.controlFill))
                }

                Picker("글씨 크기", selection: $coordinator.settings.textSize) {
                    ForEach(AppTextSize.allCases) { size in
                        Text(size.title).tag(size)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .accessibilityLabel("글씨 크기 선택")

                Text(t("단축키 ⌘+ / ⌘- / ⌘0 또는 입력창 위 '가-' / '가+' 버튼으로도 바로 조절할 수 있습니다.", "Use ⌘+ / ⌘- / ⌘0 or the A- / A+ buttons above the editor."))
                    .font(.system(size: 12))
                    .foregroundStyle(theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - Voice Settings Card

    private var voiceSettingsCard: some View {
        AppleCard(title: "음성 및 읽기 설정", systemImage: "person.wave.2.fill", badgeColor: .blue) {
            VStack(alignment: .leading, spacing: 12) {
                Picker("언어 필터", selection: $coordinator.settings.voiceFilter) {
                    ForEach(VoiceLanguageFilter.allCases) { filter in
                        Text(filter.title).tag(filter)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .accessibilityLabel("음성 언어 필터")

                Picker("설치된 음성", selection: Binding(
                    get: { coordinator.settings.selectedVoiceIdentifier ?? "" },
                    set: { coordinator.settings.selectedVoiceIdentifier = $0.isEmpty ? nil : $0 }
                )) {
                    if coordinator.filteredVoices.isEmpty {
                        Text("표시할 설치된 음성이 없습니다").tag("")
                    } else {
                        ForEach(coordinator.filteredVoices) { voice in
                            Text(voice.displayTitle).tag(voice.id)
                        }
                    }
                }
                .accessibilityLabel("사용할 음성 선택")

                Toggle("특수효과(Novelty) 음성 포함", isOn: $coordinator.settings.showNoveltyVoices)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(theme.textPrimary)
                    .toggleStyle(.switch)
                    .controlSize(.small)

                koreanVoiceBanner

                Divider()

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("읽기 속도")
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
                        .accessibilityLabel("읽기 속도 조절")
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("TTS 음량")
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
                        .accessibilityLabel("TTS 출력 음량 조절")
                }
            }
        }
    }

    private var koreanVoiceBanner: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Image(systemName: koreanBannerIcon)
                    .foregroundStyle(koreanBannerColor)
                Text(coordinator.koreanVoiceAvailability.title)
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundStyle(theme.textPrimary)
            }
            Text(coordinator.koreanVoiceAvailability.detail)
                .font(.system(size: 12))
                .foregroundStyle(theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            if case .highQualityInstalled = coordinator.koreanVoiceAvailability {
                EmptyView()
            } else {
                Button("macOS 음성 추가 방법 보기") {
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
