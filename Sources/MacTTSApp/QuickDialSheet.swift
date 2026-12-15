import AppKit
import MacTTSCore
import SwiftUI

struct QuickDialView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var coordinator: TTSCoordinator
    var onCallPlaced: () -> Void

    @State private var phoneNumber: String = ""
    @State private var autoSwitchToCallMode: Bool = true
    @State private var errorMessage: String?
    @FocusState private var isNumberFocused: Bool

    private var theme: AppTheme { AppTheme(colorScheme: colorScheme) }
    private var lang: AppLanguage { coordinator.settings.appLanguage }
    private var editorSize: CGFloat { CGFloat(coordinator.settings.textSize.editorFontSize) }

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
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                // Number Input Card
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(Color(red: 0.12, green: 0.68, blue: 0.28))
                                .frame(width: 24, height: 24)
                            Image(systemName: "phone.fill")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(.white)
                        }
                        Text(t("iPhone 연동 전화 걸기", "Dial via iPhone"))
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(theme.textPrimary)
                        Spacer()
                        if !phoneNumber.isEmpty {
                            Button {
                                phoneNumber = ""
                            } label: {
                                Text(t("지우기", "Clear"))
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(theme.textPrimary)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(Capsule().fill(theme.controlFill))
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    HStack(spacing: 8) {
                        TextField(
                            t("전화번호 입력 (예: 010-1234-5678)", "Enter number (e.g. 010-1234-5678)"),
                            text: $phoneNumber
                        )
                        .focused($isNumberFocused)
                        .textFieldStyle(.plain)
                        .font(.system(size: max(20, editorSize + 3), weight: .bold, design: .rounded).monospacedDigit())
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
                                    .font(.system(size: 17))
                                    .foregroundStyle(theme.textSecondary)
                            }
                            .buttonStyle(.plain)
                            .help(t("한 글자 지우기", "Delete last digit"))
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 12)
                    .background(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(theme.editorBg)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(isNumberFocused ? theme.accentBlue : theme.strongBorder, lineWidth: isNumberFocused ? 2 : 1)
                    )

                    // Keypad
                    VStack(spacing: 8) {
                        ForEach(keypadRows, id: \.self) { row in
                            HStack(spacing: 8) {
                                ForEach(row, id: \.self) { digit in
                                    Button {
                                        phoneNumber.append(digit)
                                    } label: {
                                        Text(digit)
                                            .font(.system(size: 22, weight: .bold, design: .rounded))
                                            .foregroundStyle(theme.textPrimary)
                                            .frame(maxWidth: .infinity)
                                            .frame(height: 50)
                                            .background(
                                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                                    .fill(theme.controlFill)
                                            )
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                                    .strokeBorder(theme.strongBorder, lineWidth: 1)
                                            )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }

                    // Primary Call Button
                    Button {
                        placeCall()
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "phone.fill")
                                .font(.system(size: 15, weight: .bold))
                            Text(t("전화 걸기 (iPhone 연동)", "Call via iPhone"))
                                .font(.system(size: 15, weight: .bold))
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .fill(canDial ? Color(red: 0.12, green: 0.68, blue: 0.28) : Color(red: 0.12, green: 0.68, blue: 0.28).opacity(0.45))
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(!canDial)
                }
                .padding(14)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(theme.cardBg)
                        .shadow(color: .black.opacity(theme.isLight ? 0.06 : 0.25), radius: 6, x: 0, y: 2)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(theme.border, lineWidth: 1)
                )

                // Call Routing Tip Card
                VStack(alignment: .leading, spacing: 10) {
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
                            "macOS 사운드 입력을 'BlackHole 2ch'로 두면 통화 연결 즉시 CallSpeak 음성이 전달됩니다.",
                            "Set macOS Sound Input to 'BlackHole 2ch' to route CallSpeak audio into your call."
                        ))
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(theme.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Button(t("사운드", "Sound")) {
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

                    if let errorMessage {
                        Text(errorMessage)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(theme.dangerText)
                    }

                    Text(t("입력한 전화번호는 개인정보 보호를 위해 저장되지 않습니다.", "Entered numbers are never saved for your privacy."))
                        .font(.system(size: 11.5))
                        .foregroundStyle(theme.textMuted)
                        .frame(maxWidth: .infinity, alignment: .center)
                }
                .padding(12)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(theme.cardBg)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(theme.border, lineWidth: 1)
                )
            }
            .padding(12)
        }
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
            onCallPlaced()
        } else {
            errorMessage = t(
                "macOS 전화 연동(FaceTime)을 열 수 없습니다. FaceTime 설정에서 'iPhone을 통한 통화'를 확인해 주세요.",
                "Could not open macOS Continuity Calling (FaceTime). Check 'Calls from iPhone' in FaceTime Settings."
            )
        }
    }
}
