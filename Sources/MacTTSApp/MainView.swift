import AppKit
import AVFoundation
import MacTTSCore
import SwiftUI

struct MainView: View {
    @ObservedObject var coordinator: TTSCoordinator
    @Binding var showSetupGuide: Bool
    @Binding var showSettings: Bool

    @State private var showAddPhraseSheet = false
    @State private var draftPhraseText = ""
    @State private var hostWindow: NSWindow?
    @FocusState private var isEditorFocused: Bool

    private let settingsPanelWidth: CGFloat = 420

    var body: some View {
        VStack(spacing: 0) {
            statusHeaderBar

            Divider().opacity(0.5)

            HStack(spacing: 0) {
                leftWorkspaceColumn
                    .frame(minWidth: 540, maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(nsColor: .windowBackgroundColor))

                if showSettings {
                    Divider().opacity(0.5)

                    settingsInspectorPane
                        .frame(width: settingsPanelWidth)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
        }
        .frame(minWidth: showSettings ? 540 + settingsPanelWidth : 540, minHeight: 620)
        .background(WindowAccessor { window in
            if hostWindow !== window {
                hostWindow = window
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
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    coordinator.refreshAudioDevices(isSystemTopologyEvent: false)
                    coordinator.refreshVoices()
                } label: {
                    Label("새로고침", systemImage: "arrow.clockwise")
                }
                .help("설치된 음성과 오디오 장치 목록을 다시 조회합니다 (⌘R)")
                .accessibilityLabel("음성 및 오디오 장치 새로고침")

                Button {
                    showSetupGuide = true
                } label: {
                    Label("안내", systemImage: "questionmark.circle")
                }
                .help("한국어 음성 추가, BlackHole 2ch 설치, 통화 앱별 연결 방법을 봅니다 (⌘⇧/)")
                .accessibilityLabel("설치 및 통화 앱 연결 안내 열기")

                Button {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) {
                        showSettings.toggle()
                    }
                } label: {
                    Label(showSettings ? "설정 닫기" : "설정", systemImage: showSettings ? "sidebar.right" : "slider.horizontal.3")
                }
                .help("음성·오디오 라우팅·자주 쓰는 문장 설정을 펼치거나 접습니다 (⌘,)")
                .accessibilityLabel(showSettings ? "설정 패널 접기" : "설정 패널 펼치기")
            }
        }
    }

    // MARK: - Window Resize Sync

    private func adjustWindowWidth(expanded: Bool) {
        guard let window = hostWindow ?? NSApp.keyWindow else { return }
        var frame = window.frame
        let delta = expanded ? settingsPanelWidth : -settingsPanelWidth
        var newWidth = max(540, frame.size.width + delta)
        if let screenFrame = window.screen?.visibleFrame {
            newWidth = min(newWidth, screenFrame.width)
            if frame.origin.x + newWidth > screenFrame.maxX {
                frame.origin.x = max(screenFrame.minX, screenFrame.maxX - newWidth)
            }
        }
        frame.size.width = newWidth
        window.setFrame(frame, display: true, animate: true)
    }

    // MARK: - Translucent Top Status Bar

    private var statusHeaderBar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 9) {
                if coordinator.status.isSpeaking {
                    LiveWaveformBars(level: coordinator.ttsLevel, active: true, tint: statusColor)
                } else {
                    Image(systemName: statusIconName)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(statusColor)
                }
                Text(coordinator.status.label)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("현재 재생 상태: \(coordinator.status.label)")

            Spacer()

            Button {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) {
                    showSettings.toggle()
                }
            } label: {
                HStack(spacing: 7) {
                    Circle()
                        .fill(connectionDotColor)
                        .frame(width: 7.5, height: 7.5)
                        .shadow(color: connectionDotColor.opacity(0.45), radius: 3)
                    Text(coordinator.connectionStatusTitle)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.primary.opacity(0.85))
                        .lineLimit(1)
                    Image(systemName: showSettings ? "chevron.right" : "chevron.left")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 5)
                .background(
                    Capsule()
                        .fill(showSettings ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.055))
                )
                .overlay(
                    Capsule()
                        .strokeBorder(
                            showSettings ? Color.accentColor.opacity(0.32) : Color.primary.opacity(0.08),
                            lineWidth: 1
                        )
                )
            }
            .buttonStyle(.plain)
            .help("클릭하여 설정 패널 펼치기/접기 (⌘,)")
            .accessibilityElement(children: .combine)
            .accessibilityLabel("오디오 연결 상태: \(coordinator.connectionStatusTitle). 설정 패널 전환")
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial)
    }

    // MARK: - Main Workspace (Single Column)

    private var leftWorkspaceColumn: some View {
        VStack(alignment: .leading, spacing: 14) {
            composerCard

            if !coordinator.quickPhrases.isEmpty {
                quickPhraseStrip
            }

            primaryControlsCard

            QueuePanel(coordinator: coordinator)
        }
        .padding(18)
    }

    private var composerCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("읽을 문장")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.primary)

                let charCount = coordinator.inputText.count
                let chunkCount = TextChunker.split(coordinator.inputText).count
                Text(chunkCount > 1 ? "\(charCount)자 · \(chunkCount)구간" : "\(charCount)자")
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.primary.opacity(0.055)))

                Spacer()

                composerActionButton(title: "붙여 넣기", systemImage: "doc.on.clipboard") {
                    if let pasted = NSPasteboard.general.string(forType: .string) {
                        coordinator.inputText = pasted
                    }
                }
                .accessibilityLabel("클립보드 텍스트 붙여 넣기")

                composerActionButton(title: "저장", systemImage: "star") {
                    draftPhraseText = coordinator.inputText
                    showAddPhraseSheet = true
                }
                .disabled(TextChunker.normalize(coordinator.inputText).isEmpty)
                .accessibilityLabel("현재 문장을 자주 쓰는 문장으로 저장")

                composerActionButton(title: "지우기", systemImage: "xmark") {
                    coordinator.inputText = ""
                }
                .disabled(coordinator.inputText.isEmpty)
                .accessibilityLabel("입력 텍스트 모두 지우기")
            }

            ZStack(alignment: .topLeading) {
                TextEditor(text: $coordinator.inputText)
                    .focused($isEditorFocused)
                    .font(.system(size: 16, weight: .regular))
                    .lineSpacing(4)
                    .scrollContentBackground(.hidden)
                    .padding(12)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color(nsColor: .textBackgroundColor))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(
                                isEditorFocused ? Color.accentColor.opacity(0.65) : Color.primary.opacity(0.09),
                                lineWidth: isEditorFocused ? 1.5 : 1
                            )
                    )
                    .accessibilityLabel("음성으로 읽을 한국어 또는 영어 문장 입력 영역")
                    .accessibilityHint("문장을 입력하거나 붙여 넣은 뒤 Command+Return으로 읽기를 시작할 수 있습니다.")

                if coordinator.inputText.isEmpty {
                    Text("여기에 한국어 또는 영어 문장을 입력하세요.\n입력한 문장은 개인정보 보호를 위해 저장되거나 외부로 전송되지 않습니다.")
                        .font(.system(size: 15))
                        .lineSpacing(4)
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 17)
                        .padding(.vertical, 14)
                        .allowsHitTesting(false)
                }
            }
            .frame(minHeight: 200, maxHeight: .infinity)
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
                .shadow(color: .black.opacity(0.045), radius: 8, x: 0, y: 2)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.075), lineWidth: 1)
        )
    }

    private func composerActionButton(title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: systemImage)
                    .font(.system(size: 11, weight: .medium))
                Text(title)
                    .font(.system(size: 11.5, weight: .medium))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Capsule().fill(Color.primary.opacity(0.055)))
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
                                    .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                                    .foregroundStyle(Color.accentColor)
                            }
                            Text(phrase.title)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(
                            Capsule()
                                .fill(Color(nsColor: .controlBackgroundColor))
                                .shadow(color: .black.opacity(0.03), radius: 3, x: 0, y: 1)
                        )
                        .overlay(
                            Capsule()
                                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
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
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 9) {
                let isCallMode = coordinator.settings.outputMode.sendsToCall
                let isEmpty = TextChunker.normalize(coordinator.inputText).isEmpty

                Button {
                    coordinator.speakInputImmediately()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: isCallMode ? "phone.arrow.up.right.fill" : "play.fill")
                            .font(.system(size: 13.5, weight: .semibold))
                        Text(isCallMode ? "통화로 읽기" : "읽기 시작")
                            .font(.system(size: 14, weight: .semibold))
                        KeycapBadge(label: "⌘↩", onAccent: true)
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(
                                isEmpty
                                    ? AnyShapeStyle(Color.accentColor.opacity(0.35))
                                    : AnyShapeStyle(
                                        LinearGradient(
                                            colors: isCallMode
                                                ? [Color(red: 0.0, green: 0.48, blue: 1.0), Color(red: 0.0, green: 0.65, blue: 0.78)]
                                                : [Color.accentColor, Color.accentColor.opacity(0.86)],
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

                secondaryActionButton(
                    title: "미리 듣기",
                    systemImage: "headphones",
                    shortcut: "⌘⌥↩",
                    disabled: isEmpty
                ) {
                    coordinator.previewInputLocally()
                }
                .accessibilityLabel("내 스피커로 미리 듣기")

                secondaryActionButton(
                    title: "대기열",
                    systemImage: "text.badge.plus",
                    shortcut: "⌘⇧↩",
                    disabled: isEmpty
                ) {
                    coordinator.enqueueInput()
                }
                .accessibilityLabel("재생 대기열에 문장 추가")
            }

            HStack(spacing: 8) {
                transportButton(
                    title: coordinator.status.isPaused ? "이어 읽기" : "일시 정지",
                    systemImage: coordinator.status.isPaused ? "play.fill" : "pause.fill",
                    tint: .primary,
                    disabled: !coordinator.status.isSpeaking && !coordinator.status.isPaused
                ) {
                    coordinator.togglePauseResume()
                }

                transportButton(
                    title: "정지",
                    systemImage: "stop.fill",
                    tint: .red,
                    disabled: !coordinator.status.isActive
                ) {
                    coordinator.stopSpeakingKeepQueue()
                }

                transportButton(
                    title: "전체 취소",
                    systemImage: "xmark.circle",
                    tint: .red,
                    disabled: !coordinator.status.isActive && coordinator.queue.isEmpty
                ) {
                    coordinator.cancelAllAndClearQueue()
                }
            }

            // Ultra-slim real-time signal bar
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.primary.opacity(0.07))
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [Color.accentColor, Color.teal],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: max(0, geo.size.width * CGFloat(min(1.0, coordinator.ttsLevel))))
                        .animation(.linear(duration: 0.08), value: coordinator.ttsLevel)
                }
            }
            .frame(height: 4.5)
            .padding(.top, 2)
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
                .shadow(color: .black.opacity(0.04), radius: 6, x: 0, y: 2)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.075), lineWidth: 1)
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
                    .font(.system(size: 12.5, weight: .medium))
                Text(title)
                    .font(.system(size: 13, weight: .medium))
            }
            .foregroundStyle(disabled ? Color.secondary.opacity(0.5) : Color.primary)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(Color.primary.opacity(disabled ? 0.03 : 0.06))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.07), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .help("단축키 \(shortcut)")
    }

    private func transportButton(
        title: String,
        systemImage: String,
        tint: Color,
        disabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: systemImage)
                    .font(.system(size: 11.5, weight: .semibold))
                Text(title)
                    .font(.system(size: 12, weight: .medium))
            }
            .foregroundStyle(disabled ? Color.secondary.opacity(0.45) : tint)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(disabled ? Color.primary.opacity(0.025) : (tint == .red ? Color.red.opacity(0.07) : Color.primary.opacity(0.05)))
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
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                    Text("설정")
                        .font(.system(size: 14, weight: .semibold))
                }
                Spacer()
                Button {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) {
                        showSettings = false
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text("접기")
                            .font(.system(size: 11.5, weight: .medium))
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Color.primary.opacity(0.06)))
                }
                .buttonStyle(.plain)
                .help("설정 패널 접기 (⌘,)")
                .accessibilityLabel("설정 패널 접기")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 11)
            .background(.ultraThinMaterial)

            Divider().opacity(0.5)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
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
                        Text("CallSpeak · 개발자 김태범 (MIT Open Source)")
                            .font(.system(size: 11))
                            .foregroundStyle(.tertiary)
                        Spacer()
                    }
                    .padding(.top, 4)
                }
                .padding(16)
            }
        }
        .background(.regularMaterial)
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
                    .font(.caption)
                    .toggleStyle(.switch)
                    .controlSize(.small)

                koreanVoiceBanner

                Divider().opacity(0.5)

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("읽기 속도")
                            .font(.system(size: 12.5, weight: .medium))
                        Spacer()
                        Text(String(format: "%.2fx", normalizedSpeedMultiplier(coordinator.settings.rate)))
                            .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.primary.opacity(0.06)))
                    }
                    Slider(value: $coordinator.settings.rate, in: 0.25...0.72)
                        .accessibilityLabel("읽기 속도 조절")
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("TTS 음량")
                            .font(.system(size: 12.5, weight: .medium))
                        Spacer()
                        Text("\(Int(round(coordinator.settings.ttsVolume * 100)))%")
                            .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.primary.opacity(0.06)))
                    }
                    Slider(value: $coordinator.settings.ttsVolume, in: 0.0...1.0)
                        .accessibilityLabel("TTS 출력 음량 조절")
                }
            }
        }
    }

    private var koreanVoiceBanner: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: koreanBannerIcon)
                    .foregroundStyle(koreanBannerColor)
                Text(coordinator.koreanVoiceAvailability.title)
                    .font(.caption.weight(.semibold))
            }
            Text(coordinator.koreanVoiceAvailability.detail)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if case .highQualityInstalled = coordinator.koreanVoiceAvailability {
                EmptyView()
            } else {
                Button("macOS 음성 추가 방법 보기") {
                    showSetupGuide = true
                }
                .buttonStyle(.link)
                .font(.caption)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(koreanBannerColor.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    // MARK: - Helpers

    private var statusIconName: String {
        switch coordinator.status {
        case .idle: return "waveform.circle"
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
        case .idle: return .secondary
        case .preparing: return .blue
        case .speaking: return .green
        case .paused: return .orange
        case .completed: return .teal
        case .deviceInterrupted: return .orange
        case .error: return .red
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
