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
    private var lang: AppLanguage { coordinator.settings.appLanguage }
    private var editorSize: CGFloat { CGFloat(coordinator.settings.textSize.editorFontSize) }
    private var uiDelta: CGFloat { CGFloat(coordinator.settings.textSize.uiDelta) }

    private func t(_ ko: String, _ en: String) -> String {
        L10n.t(ko, en, lang: lang)
    }

    private let keypadRows: [[String]] = [
        ["1", "2", "3"],
        ["4", "5", "6"],
        ["7", "8", "9"],
        ["*", "0", "#"]
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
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
                    Text(t("iPhone 연동 전화 걸기", "Dial via iPhone"))
                        .font(.system(size: 15 + uiDelta * 0.4, weight: .bold))
                        .foregroundStyle(theme.textPrimary)
                }
                Spacer()
                Button(t("닫기", "Close")) {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
            }

            // Number Display / Input Field — matches the user's selected editor text size
            HStack(spacing: 8) {
                TextField(
                    t("전화번호 입력 (예: 010-1234-5678)", "Enter number (e.g. 010-1234-5678)"),
                    text: $phoneNumber
                )
                .focused($isNumberFocused)
                .textFieldStyle(.plain)
                .font(.system(size: editorSize, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(theme.textPrimary)
                .onSubmit {
                    placeCall()
                }
                .accessibilityLabel(t("전화번호 입력", "Phone number input"))

                if !phoneNumber.isEmpty {
                    Button {
                        phoneNumber.removeLast()
                    } label: {
                        Image(systemName: "delete.left.fill")
                            .font(.system(size: 15))
                            .foregroundStyle(theme.textSecondary)
                    }
                    .buttonStyle(.plain)
                    .help(t("한 글자 지우기", "Delete last digit"))
                    .accessibilityLabel(t("한 글자 지우기", "Delete last digit"))
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(theme.editorBg)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(isNumberFocused ? theme.accentBlue : theme.strongBorder, lineWidth: isNumberFocused ? 2 : 1)
            )

            // Apple-style Dial Keypad
            VStack(spacing: 7) {
                ForEach(keypadRows, id: \.self) { row in
                    HStack(spacing: 7) {
                        ForEach(row, id: \.self) { digit in
                            Button {
                                phoneNumber.append(digit)
                            } label: {
                                Text(digit)
                                    .font(.system(size: editorSize + 1, weight: .bold, design: .rounded))
                                    .foregroundStyle(theme.textPrimary)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 40)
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
                    Toggle(
                        t("발신 시 '통화 전달 (TTS 전용)' 모드로 자동 전환", "Auto-switch to 'Call (TTS Only)' on dial"),
                        isOn: $autoSwitchToCallMode
                    )
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(theme.textPrimary)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                }

                HStack(spacing: 8) {
                    Image(systemName: "info.circle.fill")
                        .foregroundStyle(theme.accentBlue)
                    Text(t(
                        "iPhone 연동 통화 시 macOS 사운드 입력을 'BlackHole 2ch'로 두면 통화 연결 즉시 CallSpeak 음성이 전달됩니다.",
                        "Set macOS Sound Input to 'BlackHole 2ch' so CallSpeak speech routes into your iPhone call."
                    ))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(theme.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button(t("사운드 설정", "Sound")) {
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
                    Text(t("전화 걸기 (iPhone 연동)", "Call via iPhone"))
                        .font(.system(size: 14.5, weight: .bold))
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10.5)
                .background(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(canDial ? Color(red: 0.12, green: 0.68, blue: 0.28) : Color(red: 0.12, green: 0.68, blue: 0.28).opacity(0.45))
                )
            }
            .buttonStyle(.plain)
            .disabled(!canDial)
            .keyboardShortcut(.defaultAction)

            Text(t("입력한 전화번호는 개인정보 보호를 위해 저장되지 않습니다.", "Entered numbers are never saved for your privacy."))
                .font(.system(size: 11.5))
                .foregroundStyle(theme.textMuted)
                .frame(maxWidth: .infinity, alignment: .center)
        }
        .padding(16)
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
            errorMessage = t("올바른 전화번호를 입력해 주세요.", "Please enter a valid phone number.")
            return
        }
        errorMessage = nil

        if autoSwitchToCallMode && coordinator.hasVirtualAudioDevice && !coordinator.settings.outputMode.sendsToCall {
            coordinator.settings.outputMode = .callTTSOnly
        }

        if NSWorkspace.shared.open(url) {
            dismiss()
        } else {
            errorMessage = t(
                "macOS 전화 연동(FaceTime)을 열 수 없습니다. FaceTime 설정에서 'iPhone을 통한 통화'를 확인해 주세요.",
                "Could not open macOS Continuity Calling (FaceTime). Check 'Calls from iPhone' in FaceTime Settings."
            )
        }
    }
}
