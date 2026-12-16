import AppKit
import MacTTSCore
import SwiftUI

/// Centralized links for sponsoring and supporting CallSpeak development.
/// Add optional domestic/international donation URLs here whenever desired.
enum SupportLinks {
    static let githubSponsors = URL(string: "https://github.com/sponsors/samheuk7")!
    static let buyMeACoffee = URL(string: "https://buymeacoffee.com/sanbeom")!
    static let githubRepository = URL(string: "https://github.com/samheuk7/callspeak")!
    static let githubIssues = URL(string: "https://github.com/samheuk7/callspeak/issues")!
    static let developerEmail = "samheuk7@daum.net"
}

enum FeedbackCategory: String, CaseIterable, Identifiable {
    case feature
    case bug
    case question

    var id: String { rawValue }

    func title(lang: AppLanguage) -> String {
        switch self {
        case .feature: return lang == .english ? "Feature" : "기능 요청"
        case .bug: return lang == .english ? "Bug" : "버그 제보"
        case .question: return lang == .english ? "Inquiry" : "일반 문의"
        }
    }

    var titlePrefix: String {
        switch self {
        case .feature: return "[기능 요청]"
        case .bug: return "[버그 제보]"
        case .question: return "[문의]"
        }
    }

    var githubLabel: String {
        switch self {
        case .feature: return "enhancement"
        case .bug: return "bug"
        case .question: return "question"
        }
    }
}

/// Collapsible in-app Inquiries & Feature Request form embedded inside Settings.
/// Submits via pre-filled GitHub Issue, email (`mailto:`), or 1-click clipboard copy.
struct FeedbackRequestCard: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var coordinator: TTSCoordinator

    @State private var category: FeedbackCategory = .feature
    @State private var subject: String = ""
    @State private var message: String = ""
    @State private var statusFeedback: String?

    private var theme: AppTheme { AppTheme(colorScheme: colorScheme) }
    private var lang: AppLanguage { coordinator.settings.appLanguage }

    private func t(_ ko: String, _ en: String) -> String {
        L10n.t(ko, en, lang: lang)
    }

    private var hasContent: Bool {
        !subject.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
        !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        AppleCard(
            title: t("문의사항 · 기능 반영 요청", "Inquiries & Feature Requests"),
            systemImage: "envelope.badge.fill",
            badgeColor: Color(red: 0.0, green: 0.56, blue: 0.72),
            isExpanded: Binding(
                get: { coordinator.isSectionExpanded("settings.feedback") },
                set: { coordinator.setSectionExpanded("settings.feedback", $0) }
            )
        ) {
            VStack(alignment: .leading, spacing: 7) {
                Text(
                    t(
                        "불편한 점이나 추가되었으면 하는 기능을 적어 보내시면 검토 후 반영하겠습니다.",
                        "Share questions, bug reports, or feature ideas directly with the developer."
                    )
                )
                .font(.system(size: 11))
                .foregroundStyle(theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

                Picker("Category", selection: $category) {
                    ForEach(FeedbackCategory.allCases) { item in
                        Text(item.title(lang: lang)).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                TextField(
                    t("제목 (예: 단축키 추가 요청)", "Subject (e.g. Custom shortcut request)"),
                    text: $subject
                )
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .foregroundStyle(theme.textPrimary)
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(theme.editorBg))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(theme.strongBorder, lineWidth: 1))

                ZStack(alignment: .topLeading) {
                    TextEditor(text: $message)
                        .font(.system(size: 12))
                        .foregroundStyle(theme.textPrimary)
                        .scrollContentBackground(.hidden)
                        .padding(5)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(theme.editorBg))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(theme.strongBorder, lineWidth: 1))

                    if message.isEmpty {
                        Text(
                            t(
                                "문의 내용이나 원하시는 기능을 자유롭게 적어 주세요.",
                                "Describe your question, issue, or requested feature here."
                            )
                        )
                        .font(.system(size: 11.5))
                        .foregroundStyle(theme.textMuted)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 8)
                        .allowsHitTesting(false)
                    }
                }
                .frame(height: 66)

                // Primary Action: Open pre-filled GitHub Issue
                Button {
                    openGitHubIssue()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "paperplane.fill")
                            .font(.system(size: 11, weight: .bold))
                        Text(t("GitHub로 바로 보내기", "Submit via GitHub Issue"))
                            .font(.system(size: 12, weight: .bold))
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 10, weight: .bold))
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7.5)
                    .background(
                        RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                            .fill(hasContent ? theme.accentBlue : theme.accentBlue.opacity(0.5))
                    )
                }
                .buttonStyle(.plain)

                // Secondary Actions: Email + Copy
                HStack(spacing: 5) {
                    Button {
                        openEmailClient()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "envelope.fill")
                                .font(.system(size: 10.5, weight: .bold))
                                .foregroundStyle(theme.accentBlue)
                            Text(t("이메일 보내기", "Send Email"))
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(theme.textPrimary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 7.5, style: .continuous).fill(theme.controlFill))
                        .overlay(RoundedRectangle(cornerRadius: 7.5, style: .continuous).strokeBorder(theme.strongBorder, lineWidth: 1))
                    }
                    .buttonStyle(.plain)

                    Button {
                        copyFormattedInquiry()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "doc.on.doc")
                                .font(.system(size: 10.5, weight: .bold))
                                .foregroundStyle(theme.textSecondary)
                            Text(t("내용 복사", "Copy"))
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(theme.textPrimary)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 7.5, style: .continuous).fill(theme.controlFill))
                        .overlay(RoundedRectangle(cornerRadius: 7.5, style: .continuous).strokeBorder(theme.strongBorder, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }

                if let statusFeedback {
                    Text(statusFeedback)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color(red: 0.09, green: 0.62, blue: 0.34))
                }
            }
        }
    }

    private func formattedSubject() -> String {
        let trimmed = subject.trimmingCharacters(in: .whitespacesAndNewlines)
        let titleCore = trimmed.isEmpty ? t("CallSpeak 문의 / 요청", "CallSpeak Inquiry / Request") : trimmed
        return "\(category.titlePrefix) \(titleCore)"
    }

    private func formattedBody() -> String {
        let osVersion = ProcessInfo.processInfo.operatingSystemVersionString
        let appVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.1"
        #if arch(arm64)
        let arch = "Apple Silicon (arm64)"
        #else
        let arch = "Intel (x86_64)"
        #endif

        let bodyText = message.trimmingCharacters(in: .whitespacesAndNewlines)
        return """
        \(bodyText.isEmpty ? t("(여기에 상세 내용을 입력해 주세요)", "(Please describe your request here)") : bodyText)

        ---
        • CallSpeak Version: \(appVersion)
        • macOS: \(osVersion)
        • Architecture: \(arch)
        """
    }

    private func openGitHubIssue() {
        var components = URLComponents(string: "https://github.com/samheuk7/callspeak/issues/new")
        components?.queryItems = [
            URLQueryItem(name: "title", value: formattedSubject()),
            URLQueryItem(name: "body", value: formattedBody()),
            URLQueryItem(name: "labels", value: category.githubLabel)
        ]
        if let url = components?.url {
            NSWorkspace.shared.open(url)
            statusFeedback = t("GitHub 작성 페이지를 열었습니다.", "Opened pre-filled GitHub issue page.")
        }
    }

    private func openEmailClient() {
        var components = URLComponents()
        components.scheme = "mailto"
        components.path = SupportLinks.developerEmail
        components.queryItems = [
            URLQueryItem(name: "subject", value: formattedSubject()),
            URLQueryItem(name: "body", value: formattedBody())
        ]
        if let url = components.url {
            NSWorkspace.shared.open(url)
            statusFeedback = t("메일 앱에 문의 내용을 채워 열었습니다.", "Opened Mail with your inquiry pre-filled.")
        }
    }

    private func copyFormattedInquiry() {
        let full = "\(formattedSubject())\n\n\(formattedBody())"
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(full, forType: .string)
        statusFeedback = t("문의 내용과 환경 정보를 클립보드에 복사했습니다.", "Copied inquiry & system info to clipboard.")
    }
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

                // Buy Me a Coffee CTA
                Button {
                    NSWorkspace.shared.open(SupportLinks.buyMeACoffee)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "cup.and.saucer.fill")
                            .font(.system(size: 12, weight: .bold))
                        Text(t("Buy Me a Coffee로 커피 한 잔 후원", "Buy Me a Coffee"))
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
                                        Color(red: 0.94, green: 0.56, blue: 0.08),
                                        Color(red: 0.85, green: 0.42, blue: 0.06)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                    )
                }
                .buttonStyle(.plain)
                .help("https://buymeacoffee.com/sanbeom")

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
                        NSPasteboard.general.setString(
                            "\(SupportLinks.githubSponsors.absoluteString)\n\(SupportLinks.buyMeACoffee.absoluteString)",
                            forType: .string
                        )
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
