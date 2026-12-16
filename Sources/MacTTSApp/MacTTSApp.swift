import AppKit
import MacTTSCore
import SwiftUI

enum AppTab: String, CaseIterable, Identifiable {
    case speak
    case dial
    case transcript
    case settings

    var id: String { rawValue }
}

/// Manages the main NSWindow lifecycle for background menu-bar operation
/// (hide-on-close, Dock reopen, and automatic front pop-up when a phone call arrives).
@MainActor
final class AppWindowController: NSObject, NSWindowDelegate {
    static let shared = AppWindowController()

    private weak var mainWindow: NSWindow?
    private var shouldHideOnClose: () -> Bool = { true }
    var isAppTerminating = false

    func attach(window: NSWindow, shouldHideOnClose: @escaping () -> Bool) {
        self.shouldHideOnClose = shouldHideOnClose
        if mainWindow !== window {
            mainWindow = window
            window.delegate = self
            window.isReleasedWhenClosed = false
        }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if !isAppTerminating && shouldHideOnClose() {
            sender.orderOut(nil)
            return false
        }
        return true
    }

    func bringMainWindowToFront(elevateBriefly: Bool = false) {
        NSApp.unhide(nil)
        if let window = mainWindow ?? NSApp.windows.first(where: { $0.canBecomeMain }) {
            window.collectionBehavior.insert(.moveToActiveSpace)
            if window.isMiniaturized {
                window.deminiaturize(nil)
            }
            if elevateBriefly {
                window.level = .floating
            }
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            if elevateBriefly {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.65) { [weak window] in
                    window?.level = .normal
                }
            }
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
    }
}

final class AppTerminationDelegate: NSObject, NSApplicationDelegate {
    var onTerminate: (() -> Void)?
    var keepRunningInBackground: (() -> Bool)?

    func applicationWillTerminate(_ notification: Notification) {
        Task { @MainActor in
            AppWindowController.shared.isAppTerminating = true
        }
        onTerminate?()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !(keepRunningInBackground?() ?? true)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        Task { @MainActor in
            AppWindowController.shared.bringMainWindowToFront(elevateBriefly: false)
        }
        return true
    }
}

@main
struct MacTTSDesktopApp: App {
    @NSApplicationDelegateAdaptor(AppTerminationDelegate.self) private var appDelegate
    @StateObject private var coordinator = TTSCoordinator()
    @State private var showSetupGuide = false
    @State private var didBootstrapOnLaunch = false
    @State private var activeTab: AppTab = .speak

    var body: some Scene {
        WindowGroup("CallSpeak") {
            MainView(
                coordinator: coordinator,
                showSetupGuide: $showSetupGuide,
                activeTab: $activeTab
            )
            .onAppear {
                appDelegate.onTerminate = { [weak coordinator] in
                    Task { @MainActor in
                        coordinator?.shutdownForAppTermination()
                    }
                }
                appDelegate.keepRunningInBackground = { [weak coordinator] in
                    coordinator?.settings.keepRunningInBackground ?? true
                }
                coordinator.onIncomingCallPopupRequested = { [weak coordinator] _ in
                    guard let coordinator else { return }
                    if coordinator.settings.autoPopupWindowOnCall {
                        activeTab = .speak
                        AppWindowController.shared.bringMainWindowToFront(elevateBriefly: true)
                    }
                }
                if !didBootstrapOnLaunch {
                    didBootstrapOnLaunch = true
                    coordinator.refreshAllPermissions()
                    coordinator.activateAutoSwitchMonitoring()
                    if coordinator.shouldPresentInitialSetup {
                        activeTab = .settings
                    }
                }
            }
            .sheet(isPresented: $showSetupGuide) {
                SetupGuideSheet(coordinator: coordinator)
                    .frame(minWidth: 720, minHeight: 580)
            }
        }
        .windowToolbarStyle(.unified)
        .defaultSize(width: 348, height: 550)
        .commands {
            let en = (coordinator.settings.appLanguage == .english)
            CommandGroup(replacing: .appSettings) {
                Button(
                    activeTab == .settings
                        ? (en ? "Back to Speak" : "말하기 화면으로")
                        : (en ? "Open Settings" : "설정 화면 열기")
                ) {
                    activeTab = (activeTab == .settings) ? .speak : .settings
                }
                .keyboardShortcut(",", modifiers: [.command])

                Divider()

                Button(en ? "Larger Text" : "글씨 크게") {
                    coordinator.settings.textSize = coordinator.settings.textSize.stepped(by: 1)
                }
                .keyboardShortcut("+", modifiers: [.command])

                Button(en ? "Smaller Text" : "글씨 작게") {
                    coordinator.settings.textSize = coordinator.settings.textSize.stepped(by: -1)
                }
                .keyboardShortcut("-", modifiers: [.command])

                Button(en ? "Reset Text Size" : "글씨 크기 기본값") {
                    coordinator.settings.textSize = .medium
                }
                .keyboardShortcut("0", modifiers: [.command])
            }

            CommandMenu(en ? "Playback" : "재생") {
                Button(en ? "Speak" : "읽기 시작") {
                    coordinator.speakInputImmediately()
                }
                .keyboardShortcut(.return, modifiers: [.command])

                Button(en ? "Local Speaker Preview" : "내 스피커로 미리 듣기") {
                    coordinator.previewInputLocally()
                }
                .keyboardShortcut(.return, modifiers: [.command, .option])

                Button(en ? "Add to Queue" : "대기열에 추가") {
                    coordinator.enqueueInput()
                }
                .keyboardShortcut(.return, modifiers: [.command, .shift])

                Divider()

                Button(coordinator.status.isPaused ? (en ? "Resume" : "이어 읽기") : (en ? "Pause" : "일시 정지")) {
                    coordinator.togglePauseResume()
                }
                .keyboardShortcut("p", modifiers: [.command])
                .disabled(!coordinator.status.isSpeaking && !coordinator.status.isPaused)

                Button(en ? "Stop Now" : "즉시 정지") {
                    coordinator.stopSpeakingKeepQueue()
                }
                .keyboardShortcut(".", modifiers: [.command])

                Button(en ? "Cancel All & Clear Queue" : "대기열 전체 취소 및 정지") {
                    coordinator.cancelAllAndClearQueue()
                }
                .keyboardShortcut(".", modifiers: [.command, .shift])

                Divider()

                Button(en ? "Refresh Voices & Devices" : "오디오 장치 새로고침") {
                    coordinator.refreshAudioDevices(isSystemTopologyEvent: false)
                    coordinator.refreshVoices()
                }
                .keyboardShortcut("r", modifiers: [.command])

                Button(en ? "Permissions & Initial Setup" : "권한 및 초기 세팅") {
                    activeTab = .settings
                }
                .keyboardShortcut("p", modifiers: [.command, .shift])

                Button(
                    coordinator.settings.autoSwitchEnabled
                        ? (en ? "Disable Auto-Switch Mode" : "자동 전환 모드 끄기")
                        : (en ? "Enable Auto-Switch Mode" : "자동 전환 모드 켜기")
                ) {
                    coordinator.toggleAutoSwitch()
                }
                .keyboardShortcut("a", modifiers: [.command, .shift])

                Button(en ? "Setup & Call Guide" : "설치·연결 안내 보기") {
                    showSetupGuide = true
                }
                .keyboardShortcut("/", modifiers: [.command, .shift])

                Button(en ? "Sponsor CallSpeak (GitHub Sponsors)" : "CallSpeak 개발자 후원 (GitHub Sponsors)") {
                    NSWorkspace.shared.open(SupportLinks.githubSponsors)
                }

                Button(en ? "Support via Buy Me a Coffee" : "Buy Me a Coffee로 후원하기") {
                    NSWorkspace.shared.open(SupportLinks.buyMeACoffee)
                }

                Button(en ? "Dial via iPhone" : "iPhone 연동 전화 걸기") {
                    activeTab = (activeTab == .dial) ? .speak : .dial
                }
                .keyboardShortcut("d", modifiers: [.command])

                Button(
                    coordinator.captionStatus.isActive
                        ? (en ? "Stop Live Caller Captions" : "상대방 실시간 자막 중지")
                        : (en ? "Start Live Caller Captions" : "상대방 실시간 자막 시작")
                ) {
                    coordinator.toggleLiveCaptions()
                }
                .keyboardShortcut("l", modifiers: [.command])

                Button(
                    coordinator.dictationStatus.isActive
                        ? (en ? "Stop Voice Dictation" : "마이크 말해서 입력 중지")
                        : (en ? "Dictate via MacBook Mic" : "마이크로 말해서 텍스트 입력")
                ) {
                    coordinator.toggleMicDictation()
                }
                .keyboardShortcut("m", modifiers: [.command])

                Button(en ? "Call Transcript Log" : "통화 내용 기록 보기·저장") {
                    activeTab = (activeTab == .transcript) ? .speak : .transcript
                }
                .keyboardShortcut("s", modifiers: [.command])
            }

            CommandMenu(en ? "Quick Phrases" : "자주 쓰는 문장") {
                ForEach(1...9, id: \.self) { slot in
                    let phrase = coordinator.quickPhrases.first(where: { $0.shortcutSlot == slot })
                    Button(phrase.map { "[\(slot)] \($0.title)" } ?? "[\(slot)] \(en ? "Unassigned" : "지정되지 않음")") {
                        coordinator.triggerQuickPhrase(slot: slot)
                    }
                    .keyboardShortcut(KeyEquivalent(Character("\(slot)")), modifiers: [.command])
                    .disabled(phrase == nil)
                }
            }
        }

        // Background Menu Bar Extra so CallSpeak keeps watching for incoming calls even when the window is closed
        MenuBarExtra {
            let en = (coordinator.settings.appLanguage == .english)
            if let call = coordinator.detectedActiveCall {
                Text(en ? "Active Call: \(call.appName)" : "통화 감지됨: \(call.appName)")
            } else if coordinator.captionStatus.isActive {
                Text(en ? "Live Caller Captions Active" : "상대방 실시간 자막 실행 중")
            } else {
                Text(en ? "CallSpeak · Standby in Background" : "CallSpeak · 백그라운드 통화 대기 중")
            }

            Divider()

            Button(en ? "Open CallSpeak Window" : "CallSpeak 창 열기") {
                AppWindowController.shared.bringMainWindowToFront(elevateBriefly: false)
            }

            Button(
                coordinator.captionStatus.isActive
                    ? (en ? "Stop Live Captions" : "상대방 실시간 자막 중지")
                    : (en ? "Start Live Captions" : "상대방 실시간 자막 시작")
            ) {
                coordinator.toggleLiveCaptions()
                if coordinator.captionStatus.isActive {
                    activeTab = .speak
                    AppWindowController.shared.bringMainWindowToFront(elevateBriefly: false)
                }
            }

            Button(en ? "Dial via iPhone…" : "iPhone 연동 전화 걸기…") {
                activeTab = .dial
                AppWindowController.shared.bringMainWindowToFront(elevateBriefly: false)
            }

            Divider()

            Toggle(
                en ? "Keep Running in Background" : "창 닫아도 백그라운드 실행 유지",
                isOn: $coordinator.settings.keepRunningInBackground
            )

            Toggle(
                en ? "Auto Pop Up Window on Incoming Call" : "전화 오면 창 자동 띄우기",
                isOn: $coordinator.settings.autoPopupWindowOnCall
            )

            Divider()

            Button(en ? "Quit CallSpeak" : "CallSpeak 완전 종료") {
                AppWindowController.shared.isAppTerminating = true
                NSApp.terminate(nil)
            }
            .keyboardShortcut("q", modifiers: [.command])
        } label: {
            Image(systemName: (coordinator.captionStatus.isActive || coordinator.detectedActiveCall != nil) ? "waveform.circle.fill" : "captions.bubble.fill")
                .accessibilityLabel("CallSpeak")
        }
    }
}
