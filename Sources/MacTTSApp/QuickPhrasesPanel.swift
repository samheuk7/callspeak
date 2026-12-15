import MacTTSCore
import SwiftUI

struct QuickPhrasesPanel: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var coordinator: TTSCoordinator
    var onSaveCurrentInput: () -> Void

    @State private var editingPhrase: QuickPhrase?
    @State private var showNewPhraseSheet = false

    private var theme: AppTheme { AppTheme(colorScheme: colorScheme) }

    var body: some View {
        AppleCard(
            title: "자주 쓰는 문장 (⌘1~⌘9)",
            systemImage: "bolt.fill",
            badgeColor: .orange,
            trailing: {
                Button {
                    showNewPhraseSheet = true
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "plus")
                            .font(.system(size: 11, weight: .bold))
                        Text("추가")
                            .font(.system(size: 12, weight: .bold))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4.5)
                    .background(Capsule().fill(theme.accentBlue))
                    .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("새 자주 쓰는 문장 등록")
            }
        ) {
            VStack(alignment: .leading, spacing: 10) {
                Text("등록한 문장만 로컬에 보관되며, 메인 창 상단 칩과 ⌘1~9 단축키로 즉시 읽을 수 있습니다.")
                    .font(.system(size: 12))
                    .foregroundStyle(theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                if coordinator.quickPhrases.isEmpty {
                    VStack(spacing: 6) {
                        Image(systemName: "text.bubble.fill")
                            .font(.system(size: 20))
                            .foregroundStyle(theme.textMuted)
                        Text("등록된 자주 쓰는 문장이 없습니다")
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
                                .help("즉시 읽기")
                                .accessibilityLabel("\(phrase.title) 즉시 읽기")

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
                                .help("대기열에 추가")
                                .accessibilityLabel("\(phrase.title) 대기열에 추가")

                                Button {
                                    editingPhrase = phrase
                                } label: {
                                    Image(systemName: "pencil")
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(theme.textSecondary)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("\(phrase.title) 편집")

                                Button(role: .destructive) {
                                    coordinator.deleteQuickPhrase(phrase.id)
                                } label: {
                                    Image(systemName: "trash.fill")
                                        .font(.system(size: 12))
                                        .foregroundStyle(theme.dangerText)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("\(phrase.title) 삭제")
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
                onSave: { title, text, slot in
                    coordinator.addQuickPhrase(title: title, text: text, shortcutSlot: slot)
                }
            )
        }
        .sheet(item: $editingPhrase) { phrase in
            QuickPhraseEditorSheet(
                existing: phrase,
                initialText: phrase.text,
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
    @State private var title: String
    @State private var text: String
    @State private var shortcutSlot: Int

    let onSave: (String, String, Int?) -> Void

    init(
        existing: QuickPhrase?,
        initialText: String,
        onSave: @escaping (String, String, Int?) -> Void
    ) {
        self.existing = existing
        _title = State(initialValue: existing?.title ?? "")
        _text = State(initialValue: existing?.text ?? initialText)
        _shortcutSlot = State(initialValue: existing?.shortcutSlot ?? 0)
        self.onSave = onSave
    }

    var body: some View {
        let theme = AppTheme(colorScheme: colorScheme)
        VStack(alignment: .leading, spacing: 14) {
            Text(existing == nil ? "자주 쓰는 문장 등록" : "자주 쓰는 문장 편집")
                .font(.title3.weight(.bold))
                .foregroundStyle(theme.textPrimary)

            TextField("제목 (예: 잠시만 기다려 주세요)", text: $title)
                .textFieldStyle(.roundedBorder)

            VStack(alignment: .leading, spacing: 5) {
                Text("읽을 문장")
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

            Picker("단축키", selection: $shortcutSlot) {
                Text("지정 안 함").tag(0)
                ForEach(1...9, id: \.self) { slot in
                    Text("Command + \(slot)").tag(slot)
                }
            }

            HStack {
                Spacer()
                Button("취소") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button("저장") {
                    onSave(title, text, shortcutSlot == 0 ? nil : shortcutSlot)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(TextChunker.normalize(text).isEmpty)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 440)
        .background(theme.windowBg)
    }
}
