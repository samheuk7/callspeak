import MacTTSCore
import SwiftUI

struct QueuePanel: View {
    @ObservedObject var coordinator: TTSCoordinator

    var body: some View {
        let isEmpty = coordinator.activeItem == nil && coordinator.queue.isEmpty

        VStack(alignment: .leading, spacing: isEmpty ? 0 : 10) {
            HStack(spacing: 8) {
                Image(systemName: "text.line.first.and.arrowtriangle.forward")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text("재생 대기열")
                    .font(.system(size: 13, weight: .semibold))
                Text("\(coordinator.queue.count)")
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .foregroundStyle(coordinator.queue.isEmpty ? Color.secondary : Color.accentColor)
                    .padding(.horizontal, 6.5)
                    .padding(.vertical, 1.5)
                    .background(
                        Capsule().fill(
                            coordinator.queue.isEmpty
                                ? Color.primary.opacity(0.06)
                                : Color.accentColor.opacity(0.14)
                        )
                    )

                Spacer()

                if isEmpty {
                    Text("⌘⇧↩ 로 예약")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                } else {
                    Button(role: .destructive) {
                        coordinator.cancelAllAndClearQueue()
                    } label: {
                        Text("모두 비우기")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.red)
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
                                    .font(.system(size: 13))
                                    .foregroundStyle(coordinator.status.isPaused ? .orange : .green)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(current.shortPreview)
                                        .font(.system(size: 12.5, weight: .semibold))
                                        .lineLimit(1)
                                    Text("재생 중 · \(current.outputMode.shortTitle)")
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background(Color.green.opacity(0.09))
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }

                        ForEach(Array(coordinator.queue.enumerated()), id: \.element.id) { idx, item in
                            HStack(spacing: 9) {
                                Text("\(idx + 1)")
                                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                                    .foregroundStyle(.secondary)
                                    .frame(width: 18)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.shortPreview)
                                        .font(.system(size: 12.5))
                                        .lineLimit(1)
                                    Text("대기 · \(item.outputMode.shortTitle)")
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button {
                                    coordinator.removeQueueItem(item.id)
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.system(size: 13))
                                        .foregroundStyle(.tertiary)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("대기열 항목 \(idx + 1) 삭제")
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(Color.primary.opacity(0.04))
                            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                        }
                    }
                }
                .frame(maxHeight: 150)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, isEmpty ? 11 : 13)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
                .shadow(color: .black.opacity(0.035), radius: 5, x: 0, y: 1)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.075), lineWidth: 1)
        )
    }
}
