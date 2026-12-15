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

    private let settingsPanelWidth: CGFloat = 420

    var body: some View {
        VStack(spacing: 0) {
            statusHeaderBar
            Divider()

            HStack(spacing: 0) {
                leftWorkspaceColumn
                    .frame(minWidth: 540, maxWidth: .infinity, maxHeight: .infinity)

                if showSettings {
                    Divider()

                    VStack(spacing: 0) {
                        HStack {
                            Label("설정", systemImage: "slider.horizontal.3")
                                .font(.headline)
                            Spacer()
                            Button {
                                showSettings = false
                            } label: {
                                Label("접기", systemImage: "sidebar.right")
                                    .labelStyle(.iconOnly)
                            }
                            .buttonStyle(.borderless)
                            .help("설정 패널 접기 (Command + ,)")
                            .accessibilityLabel("설정 패널 접기")
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(Color(nsColor: .controlBackgroundColor))

                        Divider()

                        ScrollView {
                            VStack(alignment: .leading, spacing: 16) {
                                voiceSettingsCard
                                AudioRoutingPanel(coordinator: coordinator, showSetupGuide: $showSetupGuide)
                                QuickPhrasesPanel(
                                    coordinator: coordinator,
                                    onSaveCurrentInput: {
                                        draftPhraseText = coordinator.inputText
                                        showAddPhraseSheet = true
                                    }
                                )
                            }
                            .padding(16)
                        }
                    }
                    .frame(width: settingsPanelWidth)
                    .background(Color(nsColor: .windowBackgroundColor))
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
                .help("설치된 음성과 오디오 장치 목록을 다시 조회합니다.")
                .accessibilityLabel("음성 및 오디오 장치 새로고침")

                Button {
                    showSetupGuide = true
                } label: {
                    Label("설치·연결 안내", systemImage: "questionmark.circle")
                }
                .help("한국어 음성 추가, BlackHole 2ch 설치, 통화 앱별 연결 방법을 봅니다.")
                .accessibilityLabel("설치 및 통화 앱 연결 안내 열기")

                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        showSettings.toggle()
                    }
                } label: {
                    Label(showSettings ? "설정 닫기" : "설정", systemImage: "gearshape")
                }
                .help("음성·오디오 라우팅·자주 쓰는 문장 설정을 펼치거나 접습니다 (Command + ,).")
                .accessibilityLabel(showSettings ? "설정 패널 접기" : "설정 패널 펼치기")
            }
        }
    }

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

    // MARK: - Top Status Header

    private var statusHeaderBar: some View {
        HStack(spacing: 12) {
            statusBadge

            Spacer()

            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    showSettings.toggle()
                }
            } label: {
                HStack(spacing: 8) {
                    Circle()
                        .fill(connectionDotColor)
                        .frame(width: 9, height: 9)
                    Text(coordinator.connectionStatusTitle)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Image(systemName: showSettings ? "chevron.right.circle.fill" : "gearshape.fill")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.secondary.opacity(showSettings ? 0.14 : 0.08))
                .clipShape(Capsule())
            }
            .buttonStyle(.plain)
            .help("클릭하여 설정 패널 펼치기/접기 (Command + ,)")
            .accessibilityElement(children: .combine)
            .accessibilityLabel("오디오 연결 상태: \(coordinator.connectionStatusTitle). 설정 패널 전환")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color(nsColor: .controlBackgroundColor))
    }

    private var statusBadge: some View {
        HStack(spacing: 8) {
            Image(systemName: statusIconName)
                .foregroundStyle(statusColor)
            Text(coordinator.status.label)
                .font(.headline)
                .foregroundStyle(.primary)
                .lineLimit(2)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("현재 재생 상태: \(coordinator.status.label)")
    }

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

    // MARK: - Left Column (Text Editor + Controls + Queue)

    private var leftWorkspaceColumn: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("읽을 문장 입력")
                    .font(.headline)
                Spacer()
                let charCount = coordinator.inputText.count
                let chunkCount = TextChunker.split(coordinator.inputText).count
                Text(chunkCount > 1 ? "\(charCount)자 · \(chunkCount)구간 자동 분할" : "\(charCount)자")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("입력 글자 수 \(charCount)자")

                Button {
                    if let pasted = NSPasteboard.general.string(forType: .string) {
                        coordinator.inputText = pasted
                    }
                } label: {
                    Label("붙여 넣기", systemImage: "doc.on.clipboard")
                }
                .controlSize(.small)
                .accessibilityLabel("클립보드 텍스트 붙여 넣기")

                Button {
                    draftPhraseText = coordinator.inputText
                    showAddPhraseSheet = true
                } label: {
                    Label("자주 쓰는 문장 저장", systemImage: "star.badge.plus")
                }
                .controlSize(.small)
                .disabled(TextChunker.normalize(coordinator.inputText).isEmpty)
                .accessibilityLabel("현재 문장을 자주 쓰는 문장으로 저장")

                Button {
                    coordinator.inputText = ""
                } label: {
                    Label("지우기", systemImage: "trash")
                }
                .controlSize(.small)
                .disabled(coordinator.inputText.isEmpty)
                .accessibilityLabel("입력 텍스트 모두 지우기")
            }

            ZStack(alignment: .topLeading) {
                TextEditor(text: $coordinator.inputText)
                    .font(.system(size: 16))
                    .scrollContentBackground(.hidden)
                    .padding(10)
                    .background(Color(nsColor: .textBackgroundColor))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10)
                            .stroke(Color.secondary.opacity(0.28), lineWidth: 1)
                    )
                    .accessibilityLabel("음성으로 읽을 한국어 또는 영어 문장 입력 영역")
                    .accessibilityHint("여러 줄 텍스트를 입력하거나 붙여 넣은 뒤 Command+Return으로 읽기를 시작할 수 있습니다.")

                if coordinator.inputText.isEmpty {
                    Text("여기에 한국어 또는 영어 문장을 입력하거나 붙여 넣으세요.\n(입력한 문장은 개인정보 보호를 위해 저장되거나 외부로 전송되지 않습니다.)")
                        .font(.system(size: 15))
                        .foregroundStyle(.tertiary)
                        .padding(16)
                        .allowsHitTesting(false)
                }
            }
            .frame(minHeight: 220, maxHeight: .infinity)

            primaryControlsBar

            Divider()

            QueuePanel(coordinator: coordinator)
                .frame(minHeight: 150, maxHeight: 230)
        }
        .padding(16)
    }

    private var primaryControlsBar: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Button {
                    coordinator.speakInputImmediately()
                } label: {
                    Label(
                        coordinator.settings.outputMode.sendsToCall ? "통화로 읽기" : "읽기 시작",
                        systemImage: coordinator.settings.outputMode.sendsToCall ? "phone.arrow.up.right.fill" : "play.fill"
                    )
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .tint(coordinator.settings.outputMode.sendsToCall ? .accentColor : .blue)
                .controlSize(.large)
                .disabled(TextChunker.normalize(coordinator.inputText).isEmpty)
                .accessibilityLabel(coordinator.settings.outputMode.sendsToCall ? "통화로 즉시 읽기" : "읽기 시작")
                .accessibilityHint("단축키 Command+Return. 재생 중인 음성이 있으면 겹치지 않도록 먼저 중단한 뒤 새로 읽습니다.")

                Button {
                    coordinator.previewInputLocally()
                } label: {
                    Label("내 스피커 미리 듣기", systemImage: "headphones")
                        .padding(.vertical, 6)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .disabled(TextChunker.normalize(coordinator.inputText).isEmpty)
                .accessibilityLabel("내 스피커로 미리 듣기")
                .accessibilityHint("통화로 전달하지 않고 내 스피커나 헤드폰으로만 시험 재생합니다. 단축키 Command+Option+Return.")

                Button {
                    coordinator.enqueueInput()
                } label: {
                    Label("대기열 추가", systemImage: "text.badge.plus")
                        .padding(.vertical, 6)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .disabled(TextChunker.normalize(coordinator.inputText).isEmpty)
                .accessibilityLabel("재생 대기열에 문장 추가")
                .accessibilityHint("단축키 Command+Shift+Return")
            }

            HStack(spacing: 10) {
                Button {
                    coordinator.togglePauseResume()
                } label: {
                    Label(
                        coordinator.status.isPaused ? "이어 읽기" : "일시 정지",
                        systemImage: coordinator.status.isPaused ? "play.circle.fill" : "pause.circle.fill"
                    )
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
                .disabled(!coordinator.status.isSpeaking && !coordinator.status.isPaused)
                .accessibilityLabel(coordinator.status.isPaused ? "이어 읽기" : "일시 정지")
                .accessibilityHint("단축키 Command+P")

                Button(role: .destructive) {
                    coordinator.stopSpeakingKeepQueue()
                } label: {
                    Label("즉시 정지", systemImage: "stop.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
                .disabled(!coordinator.status.isActive)
                .accessibilityLabel("현재 음성 즉시 정지")
                .accessibilityHint("단축키 Command+마침표")

                Button(role: .destructive) {
                    coordinator.cancelAllAndClearQueue()
                } label: {
                    Label("전체 취소", systemImage: "xmark.circle.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
                .disabled(!coordinator.status.isActive && coordinator.queue.isEmpty)
                .accessibilityLabel("재생 중단 및 대기열 전체 취소")
                .accessibilityHint("단축키 Command+Shift+마침표")
            }
        }
    }

    // MARK: - Voice & Speech Settings Card

    private var voiceSettingsCard: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Picker("언어 필터", selection: $coordinator.settings.voiceFilter) {
                        ForEach(VoiceLanguageFilter.allCases) { filter in
                            Text(filter.title).tag(filter)
                        }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityLabel("음성 언어 필터")
                }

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
                    .accessibilityLabel("특수효과 음성 목록에 포함")

                koreanVoiceBanner

                Divider()

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("읽기 속도")
                            .font(.subheadline)
                        Spacer()
                        Text(String(format: "%.2fx", normalizedSpeedMultiplier(coordinator.settings.rate)))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Slider(
                        value: $coordinator.settings.rate,
                        in: 0.25...0.72
                    )
                    .accessibilityLabel("읽기 속도 조절")
                    .accessibilityValue(String(format: "%.2f배속", normalizedSpeedMultiplier(coordinator.settings.rate)))
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("TTS 음량")
                            .font(.subheadline)
                        Spacer()
                        Text("\(Int(round(coordinator.settings.ttsVolume * 100)))%")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Slider(value: $coordinator.settings.ttsVolume, in: 0.0...1.0)
                        .accessibilityLabel("TTS 출력 음량 조절")
                        .accessibilityValue("\(Int(round(coordinator.settings.ttsVolume * 100)))퍼센트")
                }
            }
            .padding(.top, 4)
        } label: {
            Label("음성 및 읽기 설정 (로컬 오프라인 처리)", systemImage: "person.wave.2.fill")
                .font(.headline)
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
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(koreanBannerColor.opacity(0.09))
        .clipShape(RoundedRectangle(cornerRadius: 8))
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
        // AVSpeechUtteranceDefaultSpeechRate is 0.5 on macOS.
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
