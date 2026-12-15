import AppKit
import MacTTSCore
import SwiftUI

struct SetupGuideSheet: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var coordinator: TTSCoordinator
    @State private var selectedTab = 0

    private var theme: AppTheme { AppTheme(colorScheme: colorScheme) }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("설치 및 통화 앱 연결 안내")
                    .font(.title2.weight(.semibold))
                Spacer()
                Button("닫기") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
            }
            .padding(16)

            Picker("안내 탭", selection: $selectedTab) {
                Text("1. 한국어 음성 추가").tag(0)
                Text("2. BlackHole 2ch 설치").tag(1)
                Text("3. 앱별 연결·호환성").tag(2)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.bottom, 12)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if selectedTab == 0 {
                        koreanVoiceGuide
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

    private var koreanVoiceGuide: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("한국어 음성 상태 및 오프라인 다운로드 방법")
                .font(.headline)

            Text(coordinator.koreanVoiceAvailability.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.blue)

            Text("""
            • 기본 내장 음성(예: Yuna 기본형): macOS에 이미 설치되어 있어 별도 다운로드나 인터넷 연결 없이 즉시 오프라인으로 사용할 수 있습니다.
            • 향상됨 / 프리미엄 음성(예: 유나 향상됨, 소라 프리미엄 등): 최초 1회 다운로드가 필요하며, 다운로드가 끝나면 이후에는 인터넷 연결 없이 완전 오프라인으로 자연스럽게 재생됩니다.
            """)
            .font(.callout)

            GroupBox("macOS 설정에서 한국어 음성 추가/업그레이드하기") {
                VStack(alignment: .leading, spacing: 6) {
                    Text("1. 시스템 설정 → 손쉬운 사용 → 읽기 및 말하기(또는 말하기 콘텐츠)로 이동합니다.")
                    Text("2. '시스템 음성' 오른쪽의 정보(i) 버튼 또는 '음성 관리…'를 클릭합니다.")
                    Text("3. 검색창에 '한국어'를 입력하고 원하는 음성(예: 유나 향상됨, 소라 등)의 다운로드 버튼을 누릅니다.")
                    Text("4. 다운로드 완료 후 이 앱의 '새로고침' 버튼을 누르면 즉시 목록에 반영됩니다.")
                }
                .font(.callout)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(6)
            }

            Button {
                if let url = URL(string: "x-apple.systempreferences:com.apple.Accessibility-Settings.extension") {
                    NSWorkspace.shared.open(url)
                }
            } label: {
                Label("macOS 손쉬운 사용 설정 열기", systemImage: "gearshape")
            }
            .buttonStyle(.borderedProminent)
        }
    }

    private var blackHoleGuide: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("가상 오디오 장치 선정: BlackHole 2ch")
                .font(.headline)

            Text("""
            • 선정 이유: Intel(x86_64) 및 최신 macOS 공식 지원, 오픈소스(GNU GPL v3.0), 활발한 유지보수(ExistentialAudio/BlackHole), 추가 지연 없는 표준 Core Audio HAL 드라이버.
            • 동작 구조: 이 앱은 Core Audio를 통해 TTS 음성을 'BlackHole 2ch' 출력으로 직접 보냅니다. 통화 앱에서는 마이크 입력으로 'BlackHole 2ch'를 선택하면 상대방에게 TTS 음성이 전달됩니다.
            """)
            .font(.callout)

            GroupBox("설치 방법 (관리자 권한 필요)") {
                VStack(alignment: .leading, spacing: 8) {
                    Text("방법 A — Homebrew로 설치 (터미널에서 실행):")
                        .font(.subheadline.weight(.semibold))
                    Text("brew install blackhole-2ch")
                        .font(.system(.callout, design: .monospaced))
                        .textSelection(.enabled)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color(nsColor: .textBackgroundColor))
                        .clipShape(RoundedRectangle(cornerRadius: 6))

                    Text("방법 B — 공식 설치 파일(.pkg):")
                        .font(.subheadline.weight(.semibold))
                    Text("ExistentialAudio/BlackHole 공식 배포 페이지에서 'BlackHole 2ch' .pkg 설치 프로그램을 내려받아 실행합니다.")
                        .font(.callout)

                    Text("안내: 설치 과정에서 macOS 관리자 암호 입력과 '시스템 설정 → 개인정보 보호 및 보안'의 드라이버/보안 승인 화면이 표시될 수 있습니다. 설치 후에는 macOS 오디오 서비스 재시작 또는 재부팅 뒤 이 앱에서 '새로고침'을 누르세요.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(6)
            }

            GroupBox("오디오 루프(하울링·상대방 음성 재유입) 방지 원칙") {
                VStack(alignment: .leading, spacing: 6) {
                    Text("1. macOS 시스템 기본 출력은 항상 'MacBook Pro 스피커' 또는 '헤드폰'으로 유지하세요. BlackHole 2ch를 시스템 기본 출력으로 지정하지 마세요.")
                    Text("2. 통화 앱의 '스피커(출력)'는 내 스피커/헤드폰으로, '마이크(입력)'만 BlackHole 2ch로 선택하세요.")
                    Text("3. 혼합 모드(마이크+TTS)와 모니터링을 함께 쓸 때는 이어폰 또는 헤드폰 사용을 권장합니다.")
                }
                .font(.callout)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(6)
            }
        }
    }

    private var compatibilityGuide: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("통화 앱별 연결 방법 및 호환성 안내")
                .font(.headline)

            compatibilityRow(
                app: "FaceTime (음성·영상 통화)",
                status: "앱 내 마이크 선택 지원 (상대방 청취 검증 대기)",
                steps: "FaceTime 실행 후 상단 메뉴바 '비디오' → 마이크에서 'BlackHole 2ch' 선택. 제어 센터의 마이크 모드는 '표준' 권장(음성 분리 모드는 합성 음성을 소음으로 오인할 수 있음)."
            )

            compatibilityRow(
                app: "Mac 일반 전화 연동 (iPhone 셀룰러 통화)",
                status: "FaceTime/시스템 입력 연동 (상대방 청취 검증 대기)",
                steps: "Mac 전화 연동은 FaceTime 및 macOS 기본 입력 장치를 따릅니다. 시스템 설정 → 사운드 → 입력에서 'BlackHole 2ch'를 선택하고 출력은 스피커/헤드폰으로 유지하세요. (주의: iPhone 단말 내부 앱 오디오 직접 제어는 별도 범위입니다.)"
            )

            compatibilityRow(
                app: "영상회의·음성통화 데스크톱 앱 (Zoom, Discord, Webex, Teams, Slack 등)",
                status: "앱 설정에서 가상 마이크 직접 선택 지원 (상대방 청취 검증 대기)",
                steps: "각 앱의 오디오/음성 설정 → 마이크(입력 장치)를 'BlackHole 2ch'로 지정하고 스피커(출력 장치)는 내 스피커/헤드폰으로 유지합니다. 노이즈 억제 기능이 TTS를 자를 경우 '낮음/끔'으로 조정하세요."
            )

            compatibilityRow(
                app: "브라우저 기반 통화 (Google Meet, Discord Web, Teams Web — Chrome / Safari)",
                status: "WebRTC 마이크 장치 선택 지원 (상대방 청취 검증 대기)",
                steps: "브라우저에 마이크 권한을 허용한 뒤 통화 화면의 오디오 설정에서 마이크를 'BlackHole 2ch'로 선택합니다. Chrome은 주소창 옆 권한 아이콘에서도 입력 장치를 전환할 수 있습니다."
            )
        }
    }

    private func compatibilityRow(app: String, status: String, steps: String) -> some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(app)
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Text(status)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text(steps)
                    .font(.caption)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(4)
        }
    }
}
