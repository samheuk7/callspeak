import AppKit
import MacTTSCore
import SwiftUI

struct QuickDialSheet: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var coordinator: TTSCoordinator

    @State private var phoneNumber: String = ""
    @State private var autoSwitchToCallMode: Bool = true
    @State private var errorMessage: String?
    @FocusState private var isNumberFocused: Bool

    private var theme: AppTheme { AppTheme(colorScheme: colorScheme) }

    private let keypadRows: [[String]] = [
        ["1", "2", "3"],
        ["4", "5", "6"],
        ["7", "8", "9"],
        ["*", "0", "#"]
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                HStack(spacing: 8) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Color.green)
                            .frame(width: 26, height: 26)
                        Image(systemName: "phone.fill")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.white)
                    }
                    Text("iPhone 연동 전화 걸기")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(theme.textPrimary)
                }
                Spacer()
                Button("닫기") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
            }

            // Number Display / Input Field
            HStack(spacing: 8) {
                TextField("전화번호 입력 (예: 010-1234-5678)", text: $phoneNumber)
                    .focused($isNumberFocused)
                    .textFieldStyle(.plain)
                    .font(.system(size: 22, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(theme.textPrimary)
                    .onSubmit {
                        placeCall()
                    }
                    .accessibilityLabel("전화번호 입력")

                if !phoneNumber.isEmpty {
                    Button {
                        phoneNumber.removeLast()
                    } label: {
                        Image(systemName: "delete.left.fill")
                            .font(.system(size: 16))
                            .foregroundStyle(theme.textSecondary)
                    }
                    .buttonStyle(.plain)
                    .help("한 글자 지우기")
                    .accessibilityLabel("한 글자 지우기")
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(theme.editorBg)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(isNumberFocused ? theme.accentBlue : theme.strongBorder, lineWidth: isNumberFocused ? 2 : 1)
            )

            // Apple-style Dial Keypad
            VStack(spacing: 8) {
                ForEach(keypadRows, id: \.self) { row in
                    HStack(spacing: 8) {
                        ForEach(row, id: \.self) { digit in
                            Button {
                                phoneNumber.append(digit)
                            } label: {
                                Text(digit)
                                    .font(.system(size: 19, weight: .bold, design: .rounded))
                                    .foregroundStyle(theme.textPrimary)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 42)
                                    .background(
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .fill(theme.cardBg)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .strokeBorder(theme.strongBorder, lineWidth: 1)
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            // Helpful call routing option & Sound Settings shortcut
            VStack(alignment: .leading, spacing: 8) {
                if coordinator.hasVirtualAudioDevice && !coordinator.settings.outputMode.sendsToCall {
                    Toggle("발신 시 '통화 전달 (TTS 전용)' 모드로 자동 전환", isOn: $autoSwitchToCallMode)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(theme.textPrimary)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }

                HStack(spacing: 8) {
                    Image(systemName: "info.circle.fill")
                        .foregroundStyle(theme.accentBlue)
                    Text("iPhone 연동 통화 시 macOS 사운드 입력을 'BlackHole 2ch'로 두면 통화 연결 즉시 CallSpeak 음성이 전달됩니다.")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(theme.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("사운드 설정") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    .controlSize(.small)
                }
                .padding(10)
                .background(Color.blue.opacity(theme.isLight ? 0.11 : 0.18))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.blue.opacity(0.35), lineWidth: 1)
                )
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            if let errorMessage {
                Text(errorMessage)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(theme.dangerText)
            }

            // Dial Action Button
            Button {
                placeCall()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "phone.fill")
                        .font(.system(size: 14, weight: .bold))
                    Text("전화 걸기 (iPhone 연동)")
                        .font(.system(size: 14.5, weight: .bold))
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 11)
                .background(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(canDial ? Color(red: 0.12, green: 0.68, blue: 0.28) : Color(red: 0.12, green: 0.68, blue: 0.28).opacity(0.45))
                )
            }
            .buttonStyle(.plain)
            .disabled(!canDial)
            .keyboardShortcut(.defaultAction)

            Text("입력한 전화번호는 개인정보 보호를 위해 저장되지 않습니다.")
                .font(.system(size: 11.5))
                .foregroundStyle(theme.textMuted)
                .frame(maxWidth: .infinity, alignment: .center)
        }
        .padding(20)
        .frame(width: 390)
        .background(theme.windowBg)
        .onAppear {
            isNumberFocused = true
        }
    }

    private var canDial: Bool {
        PhoneDialer.dialURL(for: phoneNumber) != nil
    }

    private func placeCall() {
        guard let url = PhoneDialer.dialURL(for: phoneNumber) else {
            errorMessage = "올바른 전화번호를 입력해 주세요."
            return
        }
        errorMessage = nil

        if autoSwitchToCallMode && coordinator.hasVirtualAudioDevice && !coordinator.settings.outputMode.sendsToCall {
            coordinator.settings.outputMode = .callTTSOnly
        }

        if NSWorkspace.shared.open(url) {
            dismiss()
        } else {
            errorMessage = "macOS 전화 연동(FaceTime)을 열 수 없습니다. FaceTime 설정에서 'iPhone을 통한 통화'를 확인해 주세요."
        }
    }
}
