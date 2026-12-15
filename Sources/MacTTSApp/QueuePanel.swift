import MacTTSCore
import SwiftUI

struct QueuePanel: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var coordinator: TTSCoordinator

    private var theme: AppTheme { AppTheme(colorScheme: colorScheme) }

    var body: some View {
        let isEmpty = coordinator.activeItem == nil && coordinator.queue.isEmpty

        VStack(alignment: .leading, spacing: isEmpty ? 0 : 10) {
            HStack(spacing: 8) {
                Image(systemName: "text.line.first.and.arrowtriangle.forward")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(theme.textPrimary)
                Text("재생 대기열")
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundStyle(theme.textPrimary)
                Text("\(coordinator.queue.count)")
                    .font(.system(size: 12, weight: .bold).monospacedDigit())
                    .foregroundStyle(coordinator.queue.isEmpty ? theme.textPrimary : Color.white)
                    .padding(.horizontal, 7.5)
                    .padding(.vertical, 2)
                    .background(
                        Capsule().fill(
                            coordinator.queue.isEmpty
                                ? theme.controlFill
                                : theme.accentBlue
                        )
                    )

                Spacer()

                if isEmpty {
                    Text("⌘⇧↩ 로 예약")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(theme.textMuted)
                } else {
                    Button(role: .destructive) {
                        coordinator.cancelAllAndClearQueue()
                    } label: {
                        Text("모두 비우기")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(theme.dangerText)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("재생 대기열 전체 취소 및 정지")
                }
            }

            if !isEmpty {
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
                                    Text("재생 중 · \(current.outputMode.shortTitle)")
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
                                    Text("대기 · \(item.outputMode.shortTitle)")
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
                                .accessibilityLabel("대기열 항목 \(idx + 1) 삭제")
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
        .padding(.horizontal, 14)
        .padding(.vertical, isEmpty ? 12 : 13)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(theme.cardBg)
                .shadow(color: .black.opacity(theme.isLight ? 0.05 : 0.22), radius: 5, x: 0, y: 1)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(theme.border, lineWidth: 1)
        )
    }
}
