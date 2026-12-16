import AppKit
import MacTTSCore
import SwiftUI

/// Centralized links for sponsoring and supporting CallSpeak development.
/// Add optional domestic/international donation URLs here whenever desired.
enum SupportLinks {
    static let githubSponsors = URL(string: "https://github.com/sponsors/samheuk7")!
    static let githubRepository = URL(string: "https://github.com/samheuk7/callspeak")!
    static let githubIssues = URL(string: "https://github.com/samheuk7/callspeak/issues")!
}

/// Collapsible developer sponsorship & community support card embedded in the Settings tab.
struct SupportDeveloperCard: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var coordinator: TTSCoordinator

    @State private var copiedFeedback = false

    private var theme: AppTheme { AppTheme(colorScheme: colorScheme) }
    private var lang: AppLanguage { coordinator.settings.appLanguage }

    private func t(_ ko: String, _ en: String) -> String {
        L10n.t(ko, en, lang: lang)
    }

    var body: some View {
        AppleCard(
            title: t("개발자 후원 및 응원", "Support CallSpeak"),
            systemImage: "heart.fill",
            badgeColor: Color(red: 0.88, green: 0.24, blue: 0.48),
            isExpanded: Binding(
                get: { coordinator.isSectionExpanded("settings.support") },
                set: { coordinator.setSectionExpanded("settings.support", $0) }
            )
        ) {
            VStack(alignment: .leading, spacing: 8) {
                Text(
                    t(
                        "CallSpeak은 청각장애인과 발화가 어려운 분들의 원활한 통화 소통을 돕기 위해 개발자 김태범이 지속적으로 개발·개선하는 접근성 프로젝트입니다. 후원은 지속적인 유지보수와 기능 개선에 큰 힘이 됩니다.",
                        "CallSpeak is an accessibility project maintained by TaeBeom Kim to help deaf and hard-of-hearing people communicate smoothly on phone calls. Your sponsorship directly supports ongoing development and maintenance."
                    )
                )
                .font(.system(size: 11.5))
                .foregroundStyle(theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

                // Primary Sponsor CTA
                Button {
                    NSWorkspace.shared.open(SupportLinks.githubSponsors)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "heart.fill")
                            .font(.system(size: 12, weight: .bold))
                        Text(t("GitHub Sponsors로 후원하기", "Sponsor on GitHub"))
                            .font(.system(size: 12.5, weight: .bold))
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 10.5, weight: .bold))
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [
                                        Color(red: 0.90, green: 0.24, blue: 0.48),
                                        Color(red: 0.78, green: 0.20, blue: 0.56)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                    )
                }
                .buttonStyle(.plain)
                .help("https://github.com/sponsors/samheuk7")

                // Secondary Support Actions: GitHub Star + Copy Link
                HStack(spacing: 6) {
                    Button {
                        NSWorkspace.shared.open(SupportLinks.githubRepository)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "star.fill")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(.orange)
                            Text(t("GitHub 별(★)", "Star on GitHub"))
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(theme.textPrimary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6.5)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(theme.controlFill))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(theme.strongBorder, lineWidth: 1))
                    }
                    .buttonStyle(.plain)

                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(SupportLinks.githubSponsors.absoluteString, forType: .string)
                        copiedFeedback = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                            copiedFeedback = false
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: copiedFeedback ? "checkmark" : "link")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(copiedFeedback ? Color(red: 0.09, green: 0.62, blue: 0.34) : theme.accentBlue)
                            Text(copiedFeedback ? t("복사됨", "Copied") : t("후원 링크 복사", "Copy Link"))
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(theme.textPrimary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6.5)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(theme.controlFill))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(theme.strongBorder, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}
