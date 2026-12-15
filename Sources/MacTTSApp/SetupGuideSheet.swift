import AppKit
import MacTTSCore
import SwiftUI

struct SetupGuideSheet: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var coordinator: TTSCoordinator
    @State private var selectedTab = 0

    private var theme: AppTheme { AppTheme(colorScheme: colorScheme) }
    private var lang: AppLanguage { coordinator.settings.appLanguage }

    private func t(_ ko: String, _ en: String) -> String {
        L10n.t(ko, en, lang: lang)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(t("설치 및 통화 앱 연결 안내", "Setup & Call App Guide"))
                    .font(.title2.weight(.bold))
                    .foregroundStyle(theme.textPrimary)
                Spacer()
                Button(t("닫기", "Close")) {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
            }
            .padding(16)

            Picker("Guide Tab", selection: $selectedTab) {
                Text(t("1. 음성 추가", "1. Voices")).tag(0)
                Text(t("2. BlackHole 2ch", "2. BlackHole 2ch")).tag(1)
                Text(t("3. 통화 앱 연결", "3. Call Apps")).tag(2)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 16)
            .padding(.bottom, 12)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if selectedTab == 0 {
                        voiceGuide
                    } else if selectedTab == 1 {
                        blackHoleGuide
                    } else {
                        compatibilityGuide
                    }
                }
                .padding(20)
            }
        }
        .foregroundStyle(theme.textPrimary)
        .background(theme.windowBg)
    }

    private var voiceGuide: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(t("음성 상태 및 오프라인 다운로드 방법", "Voice Status & Offline Voices"))
                .font(.headline)

            Text(coordinator.koreanVoiceAvailability.title(lang: lang))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(theme.accentBlue)

            Text(t(
                "• 기본 내장 음성: macOS에 이미 설치되어 있어 인터넷 없이 즉시 오프라인으로 사용할 수 있습니다.\n• 향상됨 / 프리미엄 음성: 최초 1회 다운로드 후에는 인터넷 없이 완전 오프라인으로 자연스럽게 재생됩니다.",
                "• Built-in voices work offline immediately without internet.\n• Enhanced / Premium voices require a one-time download in macOS Settings, then work 100% offline with more natural sound."
            ))
            .font(.callout)

            AppleCard(title: t("macOS 설정에서 음성 추가하기", "Download Voices in macOS Settings"), systemImage: "waveform", badgeColor: .blue) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(t("1. 시스템 설정 → 손쉬운 사용 → 읽기 및 말하기(말하기 콘텐츠)로 이동합니다.", "1. Open System Settings → Accessibility → Spoken Content."))
                    Text(t("2. '시스템 음성' 옆의 정보(i) 또는 '음성 관리…'를 클릭합니다.", "2. Click the (i) icon next to System Voice or 'Manage Voices…'."))
                    Text(t("3. 원하는 언어(한국어/영어)의 향상됨/프리미엄 음성을 다운로드합니다.", "3. Download Enhanced or Premium voices for Korean or English."))
                    Text(t("4. 완료 후 CallSpeak 상단의 '새로고침(⌘R)'을 누르세요.", "4. Press Refresh (⌘R) in CallSpeak."))
                }
                .font(.callout)
            }

            Button {
                if let url = URL(string: "x-apple.systempreferences:com.apple.Accessibility-Settings.extension") {
                    NSWorkspace.shared.open(url)
                }
            } label: {
                Label(t("macOS 손쉬운 사용 설정 열기", "Open macOS Accessibility Settings"), systemImage: "gearshape")
            }
            .buttonStyle(.borderedProminent)
        }
    }

    private var blackHoleGuide: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(t("가상 오디오 장치: BlackHole 2ch", "Virtual Audio Device: BlackHole 2ch"))
                .font(.headline)

            Text(t(
                "• BlackHole 2ch는 Intel(x86_64) 및 Apple Silicon macOS를 공식 지원하는 Core Audio 가상 마이크 드라이버입니다.\n• CallSpeak이 TTS 음성을 BlackHole 2ch로 보내면, 통화 앱에서 마이크를 BlackHole 2ch로 선택해 상대방에게 전달할 수 있습니다.",
                "• BlackHole 2ch is a standard macOS Core Audio virtual microphone driver supporting both Intel (x86_64) and Apple Silicon.\n• CallSpeak sends TTS audio to BlackHole 2ch, and your call app picks BlackHole 2ch as its microphone."
            ))
            .font(.callout)

            AppleCard(title: t("설치 방법", "How to Install"), systemImage: "arrow.down.circle.fill", badgeColor: .teal) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(t("Homebrew 설치 (터미널):", "Via Homebrew (Terminal):"))
                        .font(.subheadline.weight(.semibold))
                    Text("brew install blackhole-2ch && sudo killall -9 coreaudiod")
                        .font(.system(.callout, design: .monospaced))
                        .textSelection(.enabled)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(theme.editorBg)
                        .clipShape(RoundedRectangle(cornerRadius: 6))

                    Text(t("설치 후 CallSpeak에서 새로고침(⌘R)을 누르면 BlackHole 2ch가 표시됩니다.", "Press Refresh (⌘R) in CallSpeak after installation."))
                        .font(.caption)
                        .foregroundStyle(theme.textSecondary)
                }
            }

            AppleCard(title: t("오디오 루프 방지 원칙", "Loop Prevention Rules"), systemImage: "shield.checkmark.fill", badgeColor: .green) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(t("1. macOS 시스템 기본 출력과 사운드 효과 출력은 항상 내 스피커/헤드폰으로 유지하세요.", "1. Keep macOS System Output and Sound Effects on your speakers or headphones."))
                    Text(t("2. 통화 앱의 '마이크(입력)'만 BlackHole 2ch로 선택하세요.", "2. Select BlackHole 2ch ONLY as the Microphone input in your call app."))
                    Text(t("3. 혼합 모드 + 모니터링 사용 시 이어폰/헤드폰을 권장합니다.", "3. Use headphones when combining Mic + TTS Mix with monitoring."))
                }
                .font(.callout)
            }
        }
    }

    private var compatibilityGuide: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(t("통화 앱별 연결 방법", "Connecting to Call Apps"))
                .font(.headline)

            compatibilityRow(
                app: "FaceTime",
                steps: t(
                    "통화 중 상단 메뉴바 '비디오 → 마이크 → BlackHole 2ch' 선택. 제어 센터 마이크 모드는 '표준' 권장.",
                    "During a call, choose Video → Microphone → BlackHole 2ch in the menu bar. Use Standard mic mode in Control Center."
                )
            )
            compatibilityRow(
                app: t("Mac 일반 전화 연동 (iPhone)", "iPhone Continuity Calling"),
                steps: t(
                    "시스템 설정 → 사운드 → 입력에서 'BlackHole 2ch' 선택(출력은 스피커/헤드폰 유지). CallSpeak '전화(⌘D)' 탭에서 바로 발신 가능.",
                    "Set System Settings → Sound → Input to BlackHole 2ch (keep Output on speakers/headphones). Dial directly from CallSpeak's Dial tab (⌘D)."
                )
            )
            compatibilityRow(
                app: "Zoom / Discord / Teams / KakaoTalk / Google Meet",
                steps: t(
                    "각 앱의 오디오 설정에서 마이크만 'BlackHole 2ch'로 지정하고 스피커는 내 스피커/헤드폰 유지.",
                    "In each app's audio settings, set Microphone to BlackHole 2ch and keep Speaker on your speakers or headphones."
                )
            )
        }
    }

    private func compatibilityRow(app: String, steps: String) -> some View {
        AppleCard(title: app, systemImage: "phone.fill", badgeColor: .blue) {
            Text(steps)
                .font(.callout)
                .foregroundStyle(theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
