import MacTTSCore
import SwiftUI

struct QueuePanel: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var coordinator: TTSCoordinator

    private var theme: AppTheme { AppTheme(colorScheme: colorScheme) }
    private var lang: AppLanguage { coordinator.settings.appLanguage }

    private func t(_ ko: String, _ en: String) -> String {
        L10n.t(ko, en, lang: lang)
    }

    var body: some View {
        let isEmpty = coordinator.activeItem == nil && coordinator.queue.isEmpty
        let isExpanded = coordinator.isSectionExpanded("speak.queue")

        VStack(alignment: .leading, spacing: (!isEmpty && isExpanded) ? 7 : 0) {
            HStack(spacing: 6) {
                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        coordinator.toggleSection("speak.queue")
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(theme.textSecondary)
                            .frame(width: 10)
                        Image(systemName: "text.line.first.and.arrowtriangle.forward")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(theme.textPrimary)
                        Text(t("재생 대기열", "Playback Queue"))
                            .font(.system(size: 12.5, weight: .bold))
                            .foregroundStyle(theme.textPrimary)
                        Text("\(coordinator.queue.count)")
                            .font(.system(size: 11, weight: .bold).monospacedDigit())
                            .foregroundStyle(coordinator.queue.isEmpty ? theme.textPrimary : Color.white)
                            .padding(.horizontal, 6.5)
                            .padding(.vertical, 1.5)
                            .background(
                                Capsule().fill(
                                    coordinator.queue.isEmpty
                                        ? theme.controlFill
                                        : theme.accentBlue
                                )
                            )
                        Spacer(minLength: 4)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if isEmpty {
                    Text(t("⌘⇧↩ 로 예약", "⌘⇧↩ to queue"))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(theme.textMuted)
                } else {
                    Button(role: .destructive) {
                        coordinator.cancelAllAndClearQueue()
                    } label: {
                        Text(t("모두 비우기", "Clear All"))
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(theme.dangerText)
                    }
                    .buttonStyle(.plain)
                }
            }

            if !isEmpty && isExpanded {
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        if let current = coordinator.activeItem {
                            HStack(spacing: 9) {
                                Image(systemName: coordinator.status.isPaused ? "pause.circle.fill" : "speaker.wave.2.fill")
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundStyle(coordinator.status.isPaused ? .orange : .green)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(current.shortPreview)
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(theme.textPrimary)
                                        .lineLimit(1)
                                    Text("\(t("재생 중", "Speaking")) · \(current.outputMode.shortTitle(lang: lang))")
                                        .font(.system(size: 11.5, weight: .medium))
                                        .foregroundStyle(theme.textSecondary)
                                }
                                Spacer()
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background(Color.green.opacity(theme.isLight ? 0.12 : 0.18))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(Color.green.opacity(0.38), lineWidth: 1)
                            )
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }

                        ForEach(Array(coordinator.queue.enumerated()), id: \.element.id) { idx, item in
                            HStack(spacing: 9) {
                                Text("\(idx + 1)")
                                    .font(.system(size: 12, weight: .bold).monospacedDigit())
                                    .foregroundStyle(theme.textPrimary)
                                    .frame(width: 20)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.shortPreview)
                                        .font(.system(size: 13, weight: .medium))
                                        .foregroundStyle(theme.textPrimary)
                                        .lineLimit(1)
                                    Text("\(t("대기", "Queued")) · \(item.outputMode.shortTitle(lang: lang))")
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(theme.textSecondary)
                                }
                                Spacer()
                                Button {
                                    coordinator.removeQueueItem(item.id)
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.system(size: 14))
                                        .foregroundStyle(theme.textMuted)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(theme.controlFill)
                            .overlay(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .strokeBorder(theme.border, lineWidth: 1)
                            )
                            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                        }
                    }
                }
                .frame(maxHeight: 150)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7.5)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(theme.cardBg)
                .shadow(color: .black.opacity(theme.isLight ? 0.05 : 0.22), radius: 4, x: 0, y: 1)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(theme.border, lineWidth: 1)
        )
    }
}
