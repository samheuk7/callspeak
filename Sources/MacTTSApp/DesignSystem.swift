import MacTTSCore
import SwiftUI

/// Lightweight Korean / English runtime localization helper driven by AppSettings.appLanguage.
enum L10n {
    static func t(_ ko: String, _ en: String, lang: AppLanguage) -> String {
        lang == .english ? en : ko
    }
}

/// Explicit high-contrast Light/Dark palette so text is ALWAYS crisp black in Light Mode
/// and crisp white in Dark Mode across all macOS versions.
struct AppTheme {
    let colorScheme: ColorScheme

    var isLight: Bool { colorScheme == .light }

    var windowBg: Color {
        isLight ? Color(red: 0.945, green: 0.949, blue: 0.961) : Color(red: 0.095, green: 0.098, blue: 0.110)
    }

    var barBg: Color {
        isLight ? Color.white : Color(red: 0.135, green: 0.140, blue: 0.155)
    }

    var cardBg: Color {
        isLight ? Color.white : Color(red: 0.145, green: 0.150, blue: 0.168)
    }

    var editorBg: Color {
        isLight ? Color.white : Color(red: 0.110, green: 0.114, blue: 0.128)
    }

    /// True black in Light Mode, crisp off-white in Dark Mode.
    var textPrimary: Color {
        isLight ? Color(red: 0.06, green: 0.06, blue: 0.07) : Color(red: 0.96, green: 0.96, blue: 0.98)
    }

    /// Deep dark charcoal in Light Mode, bright light gray in Dark Mode.
    var textSecondary: Color {
        isLight ? Color(red: 0.22, green: 0.22, blue: 0.25) : Color(red: 0.82, green: 0.82, blue: 0.86)
    }

    /// Readable muted slate in Light Mode, readable light slate in Dark Mode.
    var textMuted: Color {
        isLight ? Color(red: 0.34, green: 0.34, blue: 0.38) : Color(red: 0.68, green: 0.68, blue: 0.72)
    }

    var textDisabled: Color {
        isLight ? Color(red: 0.45, green: 0.45, blue: 0.49) : Color(red: 0.50, green: 0.50, blue: 0.55)
    }

    var border: Color {
        isLight ? Color.black.opacity(0.16) : Color.white.opacity(0.18)
    }

    var strongBorder: Color {
        isLight ? Color.black.opacity(0.26) : Color.white.opacity(0.28)
    }

    var controlFill: Color {
        isLight ? Color.black.opacity(0.075) : Color.white.opacity(0.12)
    }

    var controlFillDisabled: Color {
        isLight ? Color.black.opacity(0.04) : Color.white.opacity(0.06)
    }

    var meterTrack: Color {
        isLight ? Color.black.opacity(0.14) : Color.white.opacity(0.16)
    }

    var dangerText: Color {
        isLight ? Color(red: 0.78, green: 0.10, blue: 0.08) : Color(red: 1.0, green: 0.36, blue: 0.33)
    }

    var accentBlue: Color {
        isLight ? Color(red: 0.0, green: 0.42, blue: 0.92) : Color(red: 0.18, green: 0.56, blue: 1.0)
    }
}

/// High-contrast Apple HIG card container.
struct AppleCard<Content: View>: View {
    @Environment(\.colorScheme) private var colorScheme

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
        let theme = AppTheme(colorScheme: colorScheme)
        VStack(alignment: .leading, spacing: 12) {
            if let title {
                HStack(spacing: 8) {
                    if let systemImage {
                        ZStack {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(badgeColor)
                                .frame(width: 24, height: 24)
                            Image(systemName: systemImage)
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(.white)
                        }
                    }
                    Text(title)
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(theme.textPrimary)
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
                .fill(theme.cardBg)
                .shadow(color: .black.opacity(theme.isLight ? 0.06 : 0.25), radius: 6, x: 0, y: 2)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(theme.border, lineWidth: 1)
        )
    }
}

/// Animated 5-bar Apple-style live audio level indicator.
struct LiveWaveformBars: View {
    @Environment(\.colorScheme) private var colorScheme
    let level: Float
    let active: Bool
    let tint: Color

    private let weights: [CGFloat] = [0.45, 0.85, 1.0, 0.72, 0.5]

    var body: some View {
        let theme = AppTheme(colorScheme: colorScheme)
        HStack(spacing: 2.5) {
            ForEach(0..<weights.count, id: \.self) { idx in
                let clamped = CGFloat(min(1.0, max(0.0, level)))
                let barHeight: CGFloat = active ? max(5, 16 * clamped * weights[idx] + 3) : 5
                Capsule()
                    .fill(active ? tint : theme.textMuted)
                    .frame(width: 3, height: barHeight)
                    .animation(.easeOut(duration: 0.09), value: barHeight)
            }
        }
        .frame(height: 19)
    }
}

/// Crisp keyboard shortcut keycap badge (e.g. "⌘↩").
struct KeycapBadge: View {
    @Environment(\.colorScheme) private var colorScheme
    let label: String
    var onAccent: Bool = false

    var body: some View {
        let theme = AppTheme(colorScheme: colorScheme)
        Text(label)
            .font(.system(size: 11, weight: .semibold, design: .rounded))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .foregroundStyle(onAccent ? Color.white : theme.textPrimary)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(onAccent ? Color.white.opacity(0.24) : theme.controlFill)
            )
    }
}
