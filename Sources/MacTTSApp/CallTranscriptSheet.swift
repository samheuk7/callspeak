import AppKit
import MacTTSCore
import SwiftUI
import UniformTypeIdentifiers

struct CallTranscriptView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var coordinator: TTSCoordinator

    @State private var feedbackMessage: String?

    private var theme: AppTheme { AppTheme(colorScheme: colorScheme) }
    private var lang: AppLanguage { coordinator.settings.appLanguage }

    private func t(_ ko: String, _ en: String) -> String {
        L10n.t(ko, en, lang: lang)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Header Card
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(theme.accentBlue)
                            .frame(width: 24, height: 24)
                        Image(systemName: "doc.text.fill")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(.white)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(t("통화 내용 텍스트 저장", "Call Transcript Log"))
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(theme.textPrimary)
                        Text(
                            t(
                                "현재 발화 \(coordinator.sessionTranscript.count)건 · 저장 전까지 디스크에 기록 안 됨",
                                "\(coordinator.sessionTranscript.count) utterances · In-memory only until saved"
                            )
                        )
                        .font(.system(size: 11.5))
                        .foregroundStyle(theme.textSecondary)
                    }
                    Spacer()
                }

                // Action Buttons Row
                HStack(spacing: 6) {
                    Button {
                        saveTranscriptToFile()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "square.and.arrow.down")
                                .font(.system(size: 12, weight: .bold))
                            Text(t(".txt 저장", "Save .txt"))
                                .font(.system(size: 12.5, weight: .bold))
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(coordinator.sessionTranscript.isEmpty ? theme.accentBlue.opacity(0.45) : theme.accentBlue)
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(coordinator.sessionTranscript.isEmpty)

                    Button {
                        let text = coordinator.formattedTranscriptText()
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(text, forType: .string)
                        feedbackMessage = t("통화 내용 전체를 클립보드에 복사했습니다.", "Copied transcript to clipboard.")
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "doc.on.doc")
                                .font(.system(size: 12, weight: .semibold))
                            Text(t("복사", "Copy"))
                                .font(.system(size: 12.5, weight: .semibold))
                        }
                        .foregroundStyle(coordinator.sessionTranscript.isEmpty ? theme.textDisabled : theme.textPrimary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(coordinator.sessionTranscript.isEmpty ? theme.controlFillDisabled : theme.controlFill)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder(coordinator.sessionTranscript.isEmpty ? theme.border : theme.strongBorder, lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(coordinator.sessionTranscript.isEmpty)

                    Button(role: .destructive) {
                        coordinator.clearSessionTranscript()
                        feedbackMessage = t("현재 통화 기록을 비웠습니다.", "Cleared current transcript.")
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "trash")
                                .font(.system(size: 12, weight: .semibold))
                            Text(t("비우기", "Clear"))
                                .font(.system(size: 12.5, weight: .semibold))
                        }
                        .foregroundStyle(coordinator.sessionTranscript.isEmpty ? theme.textDisabled : theme.dangerText)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 8)
                        .background(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(coordinator.sessionTranscript.isEmpty ? theme.controlFillDisabled : Color.red.opacity(theme.isLight ? 0.12 : 0.20))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder(coordinator.sessionTranscript.isEmpty ? theme.border : Color.red.opacity(0.40), lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(coordinator.sessionTranscript.isEmpty)
                }

                if let feedbackMessage {
                    Text(feedbackMessage)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color(red: 0.10, green: 0.62, blue: 0.26))
                }
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(theme.cardBg)
                    .shadow(color: .black.opacity(theme.isLight ? 0.06 : 0.25), radius: 5, x: 0, y: 2)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(theme.border, lineWidth: 1)
            )

            // Transcript List
            if coordinator.sessionTranscript.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "text.bubble")
                        .font(.system(size: 28))
                        .foregroundStyle(theme.textMuted)
                    Text(t("아직 기록된 발화 내용이 없습니다.", "No spoken messages yet."))
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(theme.textPrimary)
                    Text(t(
                        "통화 중 CallSpeak으로 읽은 문장들이 시간순으로 이곳에 모이며, 통화가 끝난 뒤 텍스트(.txt) 파일로 저장할 수 있습니다.",
                        "Messages spoken via CallSpeak appear here in order so you can export them as a .txt file after your call."
                    ))
                    .font(.system(size: 12))
                    .foregroundStyle(theme.textSecondary)
                    .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(20)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(theme.cardBg)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(theme.border, lineWidth: 1)
                )
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(coordinator.sessionTranscript) { entry in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    Text(formatTime(entry.timestamp))
                                        .font(.system(size: 11.5, weight: .bold).monospacedDigit())
                                        .foregroundStyle(theme.accentBlue)
                                    Text(entry.outputMode.shortTitle(lang: lang))
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(theme.textPrimary)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 1.5)
                                        .background(Capsule().fill(theme.controlFill))
                                }
                                Text(entry.text)
                                    .font(.system(size: CGFloat(coordinator.settings.textSize.editorFontSize)))
                                    .foregroundStyle(theme.textPrimary)
                                    .textSelection(.enabled)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(11)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                    .fill(theme.cardBg)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                    .strokeBorder(theme.border, lineWidth: 1)
                            )
                        }
                    }
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.windowBg)
    }

    private func saveTranscriptToFile() {
        let panel = NSSavePanel()
        panel.title = t("통화 내용 텍스트 저장", "Save Call Transcript")
        panel.nameFieldStringValue = CallTranscriptFormatter.defaultFilename()
        panel.allowedContentTypes = [.plainText]
        panel.canCreateDirectories = true

        if panel.runModal() == .OK, let url = panel.url {
            let content = coordinator.formattedTranscriptText()
            do {
                try content.write(to: url, atomically: true, encoding: .utf8)
                feedbackMessage = t("저장 완료: \(url.lastPathComponent)", "Saved: \(url.lastPathComponent)")
            } catch {
                feedbackMessage = t("저장 실패: \(error.localizedDescription)", "Save failed: \(error.localizedDescription)")
            }
        }
    }

    private func formatTime(_ date: Date) -> String {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "ko_KR")
        fmt.dateFormat = "HH:mm:ss"
        return fmt.string(from: date)
    }
}
