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
            }
            .sheet(isPresented: $showSetupGuide) {
                SetupGuideSheet(coordinator: coordinator)
                    .frame(minWidth: 720, minHeight: 580)
            }
        }
        .windowToolbarStyle(.unified)
        .defaultSize(width: 390, height: 640)
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button(activeTab == .settings ? "말하기 화면으로" : "설정 화면 열기") {
                    activeTab = (activeTab == .settings) ? .speak : .settings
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
                    coordinator.refreshVoices()
                }
                .keyboardShortcut("r", modifiers: [.command])

                Button("설치·연결 안내 보기") {
                    showSetupGuide = true
                }
                .keyboardShortcut("/", modifiers: [.command, .shift])

                Button("iPhone 연동 전화 걸기") {
                    activeTab = (activeTab == .dial) ? .speak : .dial
                }
                .keyboardShortcut("d", modifiers: [.command])

                Button("통화 내용 기록 보기·저장") {
                    activeTab = (activeTab == .transcript) ? .speak : .transcript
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
