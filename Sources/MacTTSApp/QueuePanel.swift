import MacTTSCore
import SwiftUI

struct QueuePanel: View {
    @ObservedObject var coordinator: TTSCoordinator

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("재생 대기열 (\(coordinator.queue.count))", systemImage: "list.bullet.rectangle")
                    .font(.headline)
                Spacer()
                Button(role: .destructive) {
                    coordinator.cancelAllAndClearQueue()
                } label: {
                    Label("대기열 전체 취소", systemImage: "trash")
                }
                .controlSize(.small)
                .disabled(coordinator.queue.isEmpty && !coordinator.status.isActive)
                .accessibilityLabel("재생 대기열 전체 취소 및 정지")
            }

            if coordinator.activeItem == nil && coordinator.queue.isEmpty {
                Text("대기 중인 문장이 없습니다. '대기열 추가'(Command+Shift+Return)로 여러 문장을 순서대로 예약할 수 있습니다.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        if let current = coordinator.activeItem {
                            HStack(spacing: 8) {
                                Image(systemName: coordinator.status.isPaused ? "pause.fill" : "speaker.wave.2.fill")
                                    .foregroundStyle(.green)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(current.shortPreview)
                                        .font(.callout.weight(.semibold))
                                        .lineLimit(1)
                                    Text("현재 재생 중 · \(current.outputMode.shortTitle)")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                            }
                            .padding(8)
                            .background(Color.green.opacity(0.1))
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                        }

                        ForEach(Array(coordinator.queue.enumerated()), id: \.element.id) { idx, item in
                            HStack(spacing: 8) {
                                Text("\(idx + 1)")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                    .frame(width: 20)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.shortPreview)
                                        .font(.callout)
                                        .lineLimit(1)
                                    Text("대기 중 · \(item.outputMode.shortTitle)")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button {
                                    coordinator.removeQueueItem(item.id)
                                } label: {
                                    Image(systemName: "xmark.circle")
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("대기열 항목 \(idx + 1) 삭제")
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .background(Color(nsColor: .controlBackgroundColor))
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                        }
                    }
                }
            }
        }
    }
}
