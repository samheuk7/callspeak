import MacTTSCore
import SwiftUI

struct QuickPhrasesPanel: View {
    @ObservedObject var coordinator: TTSCoordinator
    var onSaveCurrentInput: () -> Void

    @State private var editingPhrase: QuickPhrase?
    @State private var showNewPhraseSheet = false

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("사용자가 등록한 문장만 로컬에 보관됩니다.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        showNewPhraseSheet = true
                    } label: {
                        Label("문장 등록", systemImage: "plus")
                    }
                    .controlSize(.small)
                    .accessibilityLabel("새 자주 쓰는 문장 등록")
                }

                if coordinator.quickPhrases.isEmpty {
                    VStack(spacing: 6) {
                        Text("등록된 자주 쓰는 문장이 없습니다.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        Text("인사말이나 안내 문구를 등록하고 Command+1~9 단축키로 바로 읽을 수 있습니다.")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                } else {
                    VStack(spacing: 6) {
                        ForEach(coordinator.quickPhrases) { phrase in
                            HStack(spacing: 8) {
                                if let slot = phrase.shortcutSlot {
                                    Text("⌘\(slot)")
                                        .font(.caption.monospacedDigit().weight(.semibold))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Color.accentColor.opacity(0.16))
                                        .clipShape(RoundedRectangle(cornerRadius: 5))
                                }

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(phrase.title)
                                        .font(.callout.weight(.medium))
                                        .lineLimit(1)
                                    Text(phrase.text)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }

                                Spacer()

                                Button {
                                    coordinator.speakTextImmediately(phrase.text)
                                } label: {
                                    Image(systemName: "play.fill")
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .help("즉시 읽기")
                                .accessibilityLabel("\(phrase.title) 즉시 읽기")

                                Button {
                                    coordinator.enqueueText(phrase.text)
                                } label: {
                                    Image(systemName: "text.badge.plus")
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .help("대기열에 추가")
                                .accessibilityLabel("\(phrase.title) 대기열에 추가")

                                Button {
                                    editingPhrase = phrase
                                } label: {
                                    Image(systemName: "pencil")
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("\(phrase.title) 편집")

                                Button(role: .destructive) {
                                    coordinator.deleteQuickPhrase(phrase.id)
                                } label: {
                                    Image(systemName: "trash")
                                        .foregroundStyle(.red)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("\(phrase.title) 삭제")
                            }
                            .padding(8)
                            .background(Color(nsColor: .controlBackgroundColor))
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                        }
                    }
                }
            }
            .padding(.top, 4)
        } label: {
            Label("자주 쓰는 문장 및 단축키 (⌘1~⌘9)", systemImage: "bolt.circle.fill")
                .font(.headline)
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
        VStack(alignment: .leading, spacing: 14) {
            Text(existing == nil ? "자주 쓰는 문장 등록" : "자주 쓰는 문장 편집")
                .font(.title3.weight(.semibold))

            TextField("제목 (예: 잠시만 기다려 주세요)", text: $title)
                .textFieldStyle(.roundedBorder)

            VStack(alignment: .leading, spacing: 4) {
                Text("읽을 문장")
                    .font(.subheadline)
                TextEditor(text: $text)
                    .font(.body)
                    .frame(minHeight: 100)
                    .padding(6)
                    .background(Color(nsColor: .textBackgroundColor))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(Color.secondary.opacity(0.25), lineWidth: 1)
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
    }
}
