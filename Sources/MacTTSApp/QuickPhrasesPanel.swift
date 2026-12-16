import MacTTSCore
import SwiftUI

struct QuickPhrasesPanel: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var coordinator: TTSCoordinator
    var onSaveCurrentInput: () -> Void

    @State private var editingPhrase: QuickPhrase?
    @State private var showNewPhraseSheet = false

    private var theme: AppTheme { AppTheme(colorScheme: colorScheme) }
    private var lang: AppLanguage { coordinator.settings.appLanguage }

    private func t(_ ko: String, _ en: String) -> String {
        L10n.t(ko, en, lang: lang)
    }

    var body: some View {
        AppleCard(
            title: t("자주 쓰는 문장 (⌘1~⌘9)", "Quick Phrases (⌘1~⌘9)"),
            systemImage: "bolt.fill",
            badgeColor: .orange,
            isExpanded: Binding(
                get: { coordinator.isSectionExpanded("settings.phrases") },
                set: { coordinator.setSectionExpanded("settings.phrases", $0) }
            ),
            trailing: {
                Button {
                    showNewPhraseSheet = true
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "plus")
                            .font(.system(size: 11, weight: .bold))
                        Text(t("추가", "Add"))
                            .font(.system(size: 12, weight: .bold))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4.5)
                    .background(Capsule().fill(theme.accentBlue))
                    .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
            }
        ) {
            VStack(alignment: .leading, spacing: 10) {
                Text(t(
                    "등록한 문장만 로컬에 보관되며, 메인 창 상단 칩과 ⌘1~9 단축키로 즉시 읽을 수 있습니다.",
                    "Only explicitly saved phrases are stored locally. Trigger them anytime with chips or ⌘1~9."
                ))
                .font(.system(size: 12))
                .foregroundStyle(theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

                if coordinator.quickPhrases.isEmpty {
                    VStack(spacing: 6) {
                        Image(systemName: "text.bubble.fill")
                            .font(.system(size: 20))
                            .foregroundStyle(theme.textMuted)
                        Text(t("등록된 자주 쓰는 문장이 없습니다", "No quick phrases saved yet"))
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(theme.textSecondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(theme.controlFill)
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(theme.border, lineWidth: 1)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                } else {
                    VStack(spacing: 7) {
                        ForEach(coordinator.quickPhrases) { phrase in
                            HStack(spacing: 8) {
                                if let slot = phrase.shortcutSlot {
                                    Text("⌘\(slot)")
                                        .font(.system(size: 11.5, weight: .bold, design: .rounded))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2.5)
                                        .background(theme.accentBlue)
                                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                }

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(phrase.title)
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(theme.textPrimary)
                                        .lineLimit(1)
                                    Text(phrase.text)
                                        .font(.system(size: 12))
                                        .foregroundStyle(theme.textSecondary)
                                        .lineLimit(1)
                                }

                                Spacer()

                                Button {
                                    coordinator.speakTextImmediately(phrase.text)
                                } label: {
                                    Image(systemName: "play.fill")
                                        .font(.system(size: 11, weight: .bold))
                                        .frame(width: 26, height: 26)
                                        .background(Circle().fill(theme.accentBlue))
                                        .foregroundStyle(.white)
                                }
                                .buttonStyle(.plain)
                                .help(t("즉시 읽기", "Speak now"))

                                Button {
                                    coordinator.enqueueText(phrase.text)
                                } label: {
                                    Image(systemName: "text.badge.plus")
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .frame(width: 26, height: 26)
                                        .background(Circle().fill(theme.controlFill))
                                        .foregroundStyle(theme.textPrimary)
                                }
                                .buttonStyle(.plain)
                                .help(t("대기열에 추가", "Add to queue"))

                                Button {
                                    editingPhrase = phrase
                                } label: {
                                    Image(systemName: "pencil")
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(theme.textSecondary)
                                }
                                .buttonStyle(.plain)

                                Button(role: .destructive) {
                                    coordinator.deleteQuickPhrase(phrase.id)
                                } label: {
                                    Image(systemName: "trash.fill")
                                        .font(.system(size: 12))
                                        .foregroundStyle(theme.dangerText)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background(theme.controlFill)
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(theme.border, lineWidth: 1)
                            )
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                    }
                }
            }
        }
        .sheet(isPresented: $showNewPhraseSheet) {
            QuickPhraseEditorSheet(
                existing: nil,
                initialText: "",
                lang: lang,
                onSave: { title, text, slot in
                    coordinator.addQuickPhrase(title: title, text: text, shortcutSlot: slot)
                }
            )
        }
        .sheet(item: $editingPhrase) { phrase in
            QuickPhraseEditorSheet(
                existing: phrase,
                initialText: phrase.text,
                lang: lang,
                onSave: { title, text, slot in
                    var updated = phrase
                    updated.title = title
                    updated.text = text
                    updated.shortcutSlot = slot
                    coordinator.updateQuickPhrase(updated)
                }
            )
        }
    }
}

struct QuickPhraseEditorSheet: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss

    let existing: QuickPhrase?
    let lang: AppLanguage
    @State private var title: String
    @State private var text: String
    @State private var shortcutSlot: Int

    let onSave: (String, String, Int?) -> Void

    init(
        existing: QuickPhrase?,
        initialText: String,
        lang: AppLanguage = .korean,
        onSave: @escaping (String, String, Int?) -> Void
    ) {
        self.existing = existing
        self.lang = lang
        _title = State(initialValue: existing?.title ?? "")
        _text = State(initialValue: existing?.text ?? initialText)
        _shortcutSlot = State(initialValue: existing?.shortcutSlot ?? 0)
        self.onSave = onSave
    }

    private func t(_ ko: String, _ en: String) -> String {
        L10n.t(ko, en, lang: lang)
    }

    var body: some View {
        let theme = AppTheme(colorScheme: colorScheme)
        VStack(alignment: .leading, spacing: 14) {
            Text(existing == nil ? t("자주 쓰는 문장 등록", "Add Quick Phrase") : t("자주 쓰는 문장 편집", "Edit Quick Phrase"))
                .font(.title3.weight(.bold))
                .foregroundStyle(theme.textPrimary)

            TextField(t("제목 (예: 잠시만 기다려 주세요)", "Title (e.g., Please wait a moment)"), text: $title)
                .textFieldStyle(.roundedBorder)

            VStack(alignment: .leading, spacing: 5) {
                Text(t("읽을 문장", "Text to speak"))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(theme.textPrimary)
                TextEditor(text: $text)
                    .font(.body)
                    .foregroundStyle(theme.textPrimary)
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 100)
                    .padding(8)
                    .background(theme.editorBg)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(theme.strongBorder, lineWidth: 1)
                    )
            }

            Picker(t("단축키", "Shortcut"), selection: $shortcutSlot) {
                Text(t("지정 안 함", "None")).tag(0)
                ForEach(1...9, id: \.self) { slot in
                    Text("Command + \(slot)").tag(slot)
                }
            }

            HStack {
                Spacer()
                Button(t("취소", "Cancel")) {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button(t("저장", "Save")) {
                    onSave(title, text, shortcutSlot == 0 ? nil : shortcutSlot)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(TextChunker.normalize(text).isEmpty)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 390)
        .background(theme.windowBg)
    }
}
