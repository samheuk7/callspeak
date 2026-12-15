import AppKit
import MacTTSCore
import SwiftUI

final class AppTerminationDelegate: NSObject, NSApplicationDelegate {
    var onTerminate: (() -> Void)?

    func applicationWillTerminate(_ notification: Notification) {
        onTerminate?()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}

@main
struct MacTTSDesktopApp: App {
    @NSApplicationDelegateAdaptor(AppTerminationDelegate.self) private var appDelegate
    @StateObject private var coordinator = TTSCoordinator()
    @State private var showSetupGuide = false
    @State private var showSettings = false
    @State private var showDialSheet = false
    @State private var showTranscriptSheet = false

    var body: some Scene {
        WindowGroup("CallSpeak") {
            MainView(
                coordinator: coordinator,
                showSetupGuide: $showSetupGuide,
                showSettings: $showSettings,
                showDialSheet: $showDialSheet,
                showTranscriptSheet: $showTranscriptSheet
            )
            .onAppear {
                appDelegate.onTerminate = { [weak coordinator] in
                    Task { @MainActor in
                        coordinator?.shutdownForAppTermination()
                    }
                }
            }
            .sheet(isPresented: $showSetupGuide) {
                SetupGuideSheet(coordinator: coordinator)
                    .frame(minWidth: 720, minHeight: 580)
            }
            .sheet(isPresented: $showDialSheet) {
                QuickDialSheet(coordinator: coordinator)
            }
            .sheet(isPresented: $showTranscriptSheet) {
                CallTranscriptSheet(coordinator: coordinator)
            }
        }
        .windowToolbarStyle(.unified)
        .defaultSize(width: 600, height: 660)
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button(showSettings ? "설정 패널 접기" : "설정 패널 펼치기") {
                    showSettings.toggle()
                }
                .keyboardShortcut(",", modifiers: [.command])

                Divider()

                Button("글씨 크게") {
                    coordinator.settings.textSize = coordinator.settings.textSize.stepped(by: 1)
                }
                .keyboardShortcut("+", modifiers: [.command])

                Button("글씨 작게") {
                    coordinator.settings.textSize = coordinator.settings.textSize.stepped(by: -1)
                }
                .keyboardShortcut("-", modifiers: [.command])

                Button("글씨 크기 기본값") {
                    coordinator.settings.textSize = .medium
                }
                .keyboardShortcut("0", modifiers: [.command])
            }

            CommandMenu("재생") {
                Button("읽기 시작") {
                    coordinator.speakInputImmediately()
                }
                .keyboardShortcut(.return, modifiers: [.command])

                Button("내 스피커로 미리 듣기") {
                    coordinator.previewInputLocally()
                }
                .keyboardShortcut(.return, modifiers: [.command, .option])

                Button("대기열에 추가") {
                    coordinator.enqueueInput()
                }
                .keyboardShortcut(.return, modifiers: [.command, .shift])

                Divider()

                Button(coordinator.status.isPaused ? "이어 읽기" : "일시 정지") {
                    coordinator.togglePauseResume()
                }
                .keyboardShortcut("p", modifiers: [.command])
                .disabled(!coordinator.status.isSpeaking && !coordinator.status.isPaused)

                Button("즉시 정지") {
                    coordinator.stopSpeakingKeepQueue()
                }
                .keyboardShortcut(".", modifiers: [.command])

                Button("대기열 전체 취소 및 정지") {
                    coordinator.cancelAllAndClearQueue()
                }
                .keyboardShortcut(".", modifiers: [.command, .shift])

                Divider()

                Button("오디오 장치 새로고침") {
                    coordinator.refreshAudioDevices(isSystemTopologyEvent: false)
                }
                .keyboardShortcut("r", modifiers: [.command])

                Button("설치·연결 안내 보기") {
                    showSetupGuide = true
                }
                .keyboardShortcut("/", modifiers: [.command, .shift])

                Button("iPhone 연동 전화 걸기…") {
                    showDialSheet = true
                }
                .keyboardShortcut("d", modifiers: [.command])

                Button("통화 내용 텍스트 저장…") {
                    showTranscriptSheet = true
                }
                .keyboardShortcut("s", modifiers: [.command])
            }

            CommandMenu("자주 쓰는 문장") {
                ForEach(1...9, id: \.self) { slot in
                    let phrase = coordinator.quickPhrases.first(where: { $0.shortcutSlot == slot })
                    Button(phrase.map { "[\(slot)] \($0.title)" } ?? "[\(slot)] 지정되지 않음") {
                        coordinator.triggerQuickPhrase(slot: slot)
                    }
                    .keyboardShortcut(KeyEquivalent(Character("\(slot)")), modifiers: [.command])
                    .disabled(phrase == nil)
                }
            }
        }
    }
}
