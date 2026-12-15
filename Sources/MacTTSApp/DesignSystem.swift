import SwiftUI

/// Shared Apple HIG visual components for CallSpeak's native macOS interface.
struct AppleCard<Content: View>: View {
    let title: String?
    let systemImage: String?
    let badgeColor: Color
    let trailing: AnyView?
    @ViewBuilder let content: () -> Content

    init(
        title: String? = nil,
        systemImage: String? = nil,
        badgeColor: Color = .accentColor,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.title = title
        self.systemImage = systemImage
        self.badgeColor = badgeColor
        self.trailing = nil
        self.content = content
    }

    init<Trailing: View>(
        title: String,
        systemImage: String,
        badgeColor: Color = .accentColor,
        @ViewBuilder trailing: () -> Trailing,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.title = title
        self.systemImage = systemImage
        self.badgeColor = badgeColor
        self.trailing = AnyView(trailing())
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let title {
                HStack(spacing: 8) {
                    if let systemImage {
                        ZStack {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(badgeColor.gradient)
                                .frame(width: 22, height: 22)
                            Image(systemName: systemImage)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.white)
                        }
                    }
                    Text(title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.primary)
                    Spacer()
                    if let trailing {
                        trailing
                    }
                }
            }

            content()
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
                .shadow(color: .black.opacity(0.045), radius: 6, x: 0, y: 2)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.075), lineWidth: 1)
        )
    }
}

/// Animated 5-bar Apple-style live audio level indicator.
struct LiveWaveformBars: View {
    let level: Float
    let active: Bool
    let tint: Color

    private let weights: [CGFloat] = [0.45, 0.85, 1.0, 0.72, 0.5]

    var body: some View {
        HStack(spacing: 2.5) {
            ForEach(0..<weights.count, id: \.self) { idx in
                let clamped = CGFloat(min(1.0, max(0.0, level)))
                let barHeight: CGFloat = active ? max(4, 15 * clamped * weights[idx] + 3) : 4
                Capsule()
                    .fill(active ? tint : Color.secondary.opacity(0.35))
                    .frame(width: 2.5, height: barHeight)
                    .animation(.easeOut(duration: 0.09), value: barHeight)
            }
        }
        .frame(height: 18)
    }
}

/// Subtle keyboard shortcut keycap badge (e.g. "⌘↩").
struct KeycapBadge: View {
    let label: String
    var onAccent: Bool = false

    var body: some View {
        Text(label)
            .font(.system(size: 10.5, weight: .medium, design: .rounded))
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .foregroundStyle(onAccent ? Color.white.opacity(0.88) : Color.secondary)
            .background(
                RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                    .fill(onAccent ? Color.white.opacity(0.18) : Color.primary.opacity(0.06))
            )
    }
}
