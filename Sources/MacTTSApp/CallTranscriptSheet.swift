import AppKit
import MacTTSCore
import SwiftUI
import UniformTypeIdentifiers

struct CallTranscriptSheet: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var coordinator: TTSCoordinator

    @State private var feedbackMessage: String?

    private var theme: AppTheme { AppTheme(colorScheme: colorScheme) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                HStack(spacing: 8) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(theme.accentBlue)
                            .frame(width: 26, height: 26)
                        Image(systemName: "doc.text.fill")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.white)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text("통화 내용 텍스트 저장")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(theme.textPrimary)
                        Text("현재 세션 발화 \(coordinator.sessionTranscript.count)건 · 직접 저장하기 전까지 디스크에 기록되지 않습니다")
                            .font(.system(size: 11.5))
                            .foregroundStyle(theme.textSecondary)
                    }
                }
                Spacer()
                Button("닫기") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
            }

            if coordinator.sessionTranscript.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "text.bubble")
                        .font(.system(size: 28))
                        .foregroundStyle(theme.textMuted)
                    Text("아직 기록된 발화 내용이 없습니다.")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(theme.textPrimary)
                    Text("통화 중 CallSpeak으로 읽은 문장들이 시간순으로 이곳에 모이며, 통화가 끝난 뒤 텍스트(.txt) 파일로 저장할 수 있습니다.")
                        .font(.system(size: 12.5))
                        .foregroundStyle(theme.textSecondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(24)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(theme.cardBg)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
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
                                    Text(entry.outputMode.shortTitle)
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
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(theme.cardBg)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(theme.border, lineWidth: 1)
                            )
                        }
                    }
                }
            }

            if let feedbackMessage {
                Text(feedbackMessage)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.green)
            }

            HStack(spacing: 8) {
                Button(role: .destructive) {
                    coordinator.clearSessionTranscript()
                    feedbackMessage = "현재 통화 기록을 비웠습니다."
                } label: {
                    Label("기록 비우기", systemImage: "trash")
                }
                .disabled(coordinator.sessionTranscript.isEmpty)

                Button {
                    let text = coordinator.formattedTranscriptText()
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                    feedbackMessage = "통화 내용 전체를 클립보드에 복사했습니다."
                } label: {
                    Label("전체 복사", systemImage: "doc.on.doc")
                }
                .disabled(coordinator.sessionTranscript.isEmpty)

                Spacer()

                Button {
                    saveTranscriptToFile()
                } label: {
                    Label("텍스트 파일로 저장 (.txt)", systemImage: "square.and.arrow.down")
                }
                .buttonStyle(.borderedProminent)
                .disabled(coordinator.sessionTranscript.isEmpty)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 390, height: 480)
        .background(theme.windowBg)
    }

    private func saveTranscriptToFile() {
        let panel = NSSavePanel()
        panel.title = "통화 내용 텍스트 저장"
        panel.nameFieldStringValue = CallTranscriptFormatter.defaultFilename()
        panel.allowedContentTypes = [.plainText]
        panel.canCreateDirectories = true

        if panel.runModal() == .OK, let url = panel.url {
            let content = coordinator.formattedTranscriptText()
            do {
                try content.write(to: url, atomically: true, encoding: .utf8)
                feedbackMessage = "저장 완료: \(url.lastPathComponent)"
            } catch {
                feedbackMessage = "저장 실패: \(error.localizedDescription)"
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
