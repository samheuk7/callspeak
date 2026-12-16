import AppKit
import CoreGraphics
import CoreText
import MacTTSCore
import SwiftUI
import UniformTypeIdentifiers

struct CallTranscriptView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var coordinator: TTSCoordinator

    /// `nil` means viewing the active (current) call page; otherwise an archived `CallSessionRecord.id`.
    @State private var selectedArchivedCallID: UUID?
    @State private var feedbackMessage: String?

    private var theme: AppTheme { AppTheme(colorScheme: colorScheme) }
    private var lang: AppLanguage { coordinator.settings.appLanguage }

    private func t(_ ko: String, _ en: String) -> String {
        L10n.t(ko, en, lang: lang)
    }

    private var activeRecord: CallSessionRecord {
        if let id = selectedArchivedCallID,
           let match = coordinator.completedCalls.first(where: { $0.id == id }) {
            return match
        }
        return coordinator.currentCallRecord()
    }

    private var isViewingCurrentCall: Bool {
        selectedArchivedCallID == nil || !coordinator.completedCalls.contains(where: { $0.id == selectedArchivedCallID })
    }

    private var displayedEntries: [CallTranscriptEntry] {
        activeRecord.entries
    }

    private var summaryReport: CallSummaryReport {
        coordinator.summaryReport(for: activeRecord)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // Header & Export Card
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(theme.accentBlue)
                            .frame(width: 24, height: 24)
                        Image(systemName: "doc.text.fill")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(.white)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(t("통화 요약 · 1페이지 저장", "Call Summary · 1-Page Export"))
                            .font(.system(size: 13.5, weight: .bold))
                            .foregroundStyle(theme.textPrimary)
                        Text(
                            t(
                                "\(activeRecord.title) · 발화 \(displayedEntries.count)건 (상대방 \(summaryReport.remoteCount) · 나 \(summaryReport.myCount))",
                                "\(activeRecord.title) · \(displayedEntries.count) turns (Caller \(summaryReport.remoteCount) · Me \(summaryReport.myCount))"
                            )
                        )
                        .font(.system(size: 11))
                        .foregroundStyle(theme.textSecondary)
                        .lineLimit(1)
                    }
                    Spacer()

                    Button {
                        coordinator.toggleLiveCaptions()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: coordinator.captionStatus.isActive ? "stop.fill" : "ear.badge.waveform")
                                .font(.system(size: 10, weight: .bold))
                            Text(coordinator.captionStatus.isActive ? t("자막 중지", "Stop") : t("실시간 자막", "Live STT"))
                                .font(.system(size: 10.5, weight: .bold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4.5)
                        .background(
                            Capsule()
                                .fill(coordinator.captionStatus.isActive ? Color(red: 0.85, green: 0.22, blue: 0.20) : Color(red: 0.09, green: 0.62, blue: 0.34))
                        )
                    }
                    .buttonStyle(.plain)
                }

                // Per-Call 1-Page Selector Strip (when multiple calls exist or current call has entries)
                if !coordinator.completedCalls.isEmpty || !coordinator.sessionTranscript.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 5) {
                            pageChip(
                                title: t("현재 통화", "Current"),
                                count: coordinator.sessionTranscript.count,
                                selected: isViewingCurrentCall
                            ) {
                                selectedArchivedCallID = nil
                            }

                            ForEach(coordinator.completedCalls.reversed()) { call in
                                pageChip(
                                    title: "\(t("통화", "Call")) #\(call.callNumber) (\(shortTime(call.startedAt)))",
                                    count: call.entries.count,
                                    selected: selectedArchivedCallID == call.id
                                ) {
                                    selectedArchivedCallID = call.id
                                }
                            }

                            if !coordinator.sessionTranscript.isEmpty {
                                Button {
                                    coordinator.startNewCallSession()
                                    selectedArchivedCallID = nil
                                    feedbackMessage = t("이전 통화를 1페이지로 보관하고 새 통화 페이지를 시작했습니다.", "Archived previous call and started a new call page.")
                                } label: {
                                    HStack(spacing: 3) {
                                        Image(systemName: "plus")
                                            .font(.system(size: 10, weight: .bold))
                                        Text(t("새 통화 페이지", "New Call"))
                                            .font(.system(size: 10.5, weight: .semibold))
                                    }
                                    .foregroundStyle(theme.accentBlue)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(Capsule().fill(theme.accentBlue.opacity(theme.isLight ? 0.10 : 0.18)))
                                }
                                .buttonStyle(.plain)
                                .help(t("현재 통화를 별도 페이지로 분리하고 다음 통화를 새로 시작합니다", "Archive this call onto its own page and begin a fresh call page"))
                            }
                        }
                    }
                }

                // Export & Action Buttons Row (.txt 1-page | .pdf 1-page | Copy | Clear)
                HStack(spacing: 5) {
                    Button {
                        saveOnePageTextFile()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "doc.plaintext")
                                .font(.system(size: 11.5, weight: .bold))
                            Text(t(".txt 1페이지", "Save .txt"))
                                .font(.system(size: 11.5, weight: .bold))
                                .lineLimit(1)
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7.5)
                        .background(
                            RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                                .fill(displayedEntries.isEmpty ? theme.accentBlue.opacity(0.45) : theme.accentBlue)
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(displayedEntries.isEmpty)
                    .help(t("현재 통화 1건의 요약·일정·전체 대화를 1페이지 .txt 리포트로 저장", "Save this single call summary & transcript as a 1-page .txt report"))

                    Button {
                        saveOnePagePDFFile()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "doc.richtext.fill")
                                .font(.system(size: 11.5, weight: .bold))
                            Text(t(".pdf 1페이지", "Save .pdf"))
                                .font(.system(size: 11.5, weight: .bold))
                                .lineLimit(1)
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7.5)
                        .background(
                            RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                                .fill(displayedEntries.isEmpty ? Color(red: 0.09, green: 0.62, blue: 0.34).opacity(0.45) : Color(red: 0.09, green: 0.62, blue: 0.34))
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(displayedEntries.isEmpty)
                    .help(t("현재 통화 1건을 A4 1페이지 PDF 요약 보고서로 저장", "Export this call as a crisp single-page A4 PDF report"))

                    Button {
                        let text = coordinator.formattedOnePageReport(for: activeRecord)
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(text, forType: .string)
                        feedbackMessage = t("통화 요약과 전체 내용을 클립보드에 복사했습니다.", "Copied call summary & transcript to clipboard.")
                    } label: {
                        Image(systemName: "doc.on.doc")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(displayedEntries.isEmpty ? theme.textDisabled : theme.textPrimary)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 7.5)
                            .background(
                                RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                                    .fill(displayedEntries.isEmpty ? theme.controlFillDisabled : theme.controlFill)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                                    .strokeBorder(displayedEntries.isEmpty ? theme.border : theme.strongBorder, lineWidth: 1)
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(displayedEntries.isEmpty)
                    .help(t("요약 포함 전체 복사", "Copy full 1-page report"))

                    Button(role: .destructive) {
                        if isViewingCurrentCall {
                            coordinator.clearSessionTranscript()
                            feedbackMessage = t("현재 통화 페이지를 비웠습니다.", "Cleared current call page.")
                        } else if let id = selectedArchivedCallID {
                            coordinator.deleteArchivedCall(id)
                            selectedArchivedCallID = nil
                            feedbackMessage = t("선택한 통화 페이지를 삭제했습니다.", "Deleted archived call page.")
                        }
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(displayedEntries.isEmpty ? theme.textDisabled : theme.dangerText)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 7.5)
                            .background(
                                RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                                    .fill(displayedEntries.isEmpty ? theme.controlFillDisabled : Color.red.opacity(theme.isLight ? 0.12 : 0.20))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                                    .strokeBorder(displayedEntries.isEmpty ? theme.border : Color.red.opacity(0.40), lineWidth: 1)
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(displayedEntries.isEmpty)
                    .help(t("이 통화 페이지 비우기", "Clear this call page"))
                }

                if let feedbackMessage {
                    Text(feedbackMessage)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Color(red: 0.10, green: 0.62, blue: 0.26))
                }
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(theme.cardBg)
                    .shadow(color: .black.opacity(theme.isLight ? 0.05 : 0.22), radius: 4, x: 0, y: 1.5)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(theme.border, lineWidth: 1)
            )

            // Main Single-Page Scroll Area: [Call Summary Card] + [Two-Way Dialogue]
            if displayedEntries.isEmpty && (!isViewingCurrentCall || coordinator.liveCaptionText.isEmpty) {
                VStack(spacing: 8) {
                    Image(systemName: "doc.text.magnifyingglass")
                        .font(.system(size: 28))
                        .foregroundStyle(theme.textMuted)
                    Text(t("아직 기록된 통화 내용이 없습니다.", "No call transcript yet."))
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(theme.textPrimary)
                    Text(t(
                        "한 통화가 한 페이지로 자동 정리됩니다. 통화 핵심 요약·시간/일정·요청·후속 조치와 전체 대화를 .txt 또는 A4 1페이지 .pdf로 저장할 수 있습니다.",
                        "Each call is organized as its own single page with an automatic summary, extracted schedules/action items, and full transcript exportable to .txt or 1-page .pdf."
                    ))
                    .font(.system(size: 12))
                    .foregroundStyle(theme.textSecondary)
                    .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(20)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(theme.cardBg)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(theme.border, lineWidth: 1)
                )
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 6) {
                            // Automatic Call Summary & Highlights Card (Collapsible)
                            if !displayedEntries.isEmpty {
                                callSummaryCard
                            }

                            // Full Two-Way Dialogue Section Header (Collapsible)
                            let dialogueExpanded = coordinator.isSectionExpanded("transcript.dialogue")
                            Button {
                                withAnimation(.easeInOut(duration: 0.16)) {
                                    coordinator.toggleSection("transcript.dialogue")
                                }
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: dialogueExpanded ? "chevron.down" : "chevron.right")
                                        .font(.system(size: 9.5, weight: .bold))
                                        .foregroundStyle(theme.textSecondary)
                                        .frame(width: 10)
                                    Text(t("전체 대화 내용", "Full Conversation"))
                                        .font(.system(size: 11.5, weight: .bold))
                                        .foregroundStyle(theme.textSecondary)
                                    Spacer()
                                    Text(CallSummaryEngine.formatDuration(summaryReport.durationSeconds, lang: lang))
                                        .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                                        .foregroundStyle(theme.textMuted)
                                }
                                .padding(.horizontal, 4)
                                .padding(.vertical, 2)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            if dialogueExpanded {
                                ForEach(displayedEntries) { entry in
                                    let isRemote = (entry.speaker == .remote)
                                    let speakerColor = isRemote ? Color(red: 0.09, green: 0.62, blue: 0.34) : theme.accentBlue

                                    VStack(alignment: .leading, spacing: 3) {
                                        HStack(spacing: 5) {
                                            Text(entry.speaker.label(lang: lang))
                                                .font(.system(size: 10, weight: .bold))
                                                .foregroundStyle(.white)
                                                .padding(.horizontal, 6.5)
                                                .padding(.vertical, 1)
                                                .background(Capsule().fill(speakerColor))

                                            Text(formatTime(entry.timestamp))
                                                .font(.system(size: 10.5, weight: .bold).monospacedDigit())
                                                .foregroundStyle(speakerColor)

                                            Text(
                                                isRemote
                                                    ? t("실시간 자막", "Live STT")
                                                    : entry.outputMode.shortTitle(lang: lang)
                                            )
                                            .font(.system(size: 9.5, weight: .semibold))
                                            .foregroundStyle(theme.textSecondary)
                                            .padding(.horizontal, 5.5)
                                            .padding(.vertical, 1)
                                            .background(Capsule().fill(theme.controlFill))
                                        }
                                        Text(entry.text)
                                            .font(.system(size: CGFloat(coordinator.settings.textSize.editorFontSize)))
                                            .foregroundStyle(theme.textPrimary)
                                            .textSelection(.enabled)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                    .padding(8)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(
                                        RoundedRectangle(cornerRadius: 9.5, style: .continuous)
                                            .fill(isRemote ? Color(red: 0.09, green: 0.62, blue: 0.34).opacity(theme.isLight ? 0.08 : 0.14) : theme.cardBg)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 9.5, style: .continuous)
                                            .strokeBorder(isRemote ? Color(red: 0.09, green: 0.62, blue: 0.34).opacity(0.35) : theme.border, lineWidth: 1)
                                    )
                                    .id(entry.id)
                                }

                                if isViewingCurrentCall && !coordinator.liveCaptionText.isEmpty {
                                    VStack(alignment: .leading, spacing: 3) {
                                        HStack(spacing: 5) {
                                            Circle()
                                                .fill(Color(red: 0.10, green: 0.68, blue: 0.32))
                                                .frame(width: 6.5, height: 6.5)
                                            Text(t("상대방 (인식 중…)", "Caller (Live…)"))
                                                .font(.system(size: 10.5, weight: .bold))
                                                .foregroundStyle(Color(red: 0.09, green: 0.62, blue: 0.34))
                                        }
                                        Text(coordinator.liveCaptionText)
                                            .font(.system(size: CGFloat(coordinator.settings.textSize.editorFontSize), weight: .medium))
                                            .foregroundStyle(theme.textPrimary)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                    .padding(8)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(
                                        RoundedRectangle(cornerRadius: 9.5, style: .continuous)
                                            .fill(Color(red: 0.09, green: 0.62, blue: 0.34).opacity(theme.isLight ? 0.12 : 0.20))
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 9.5, style: .continuous)
                                            .strokeBorder(Color(red: 0.09, green: 0.62, blue: 0.34).opacity(0.55), lineWidth: 1.5)
                                    )
                                    .id("transcript-live-tail")
                                }
                            }
                        }
                    }
                    .onChange(of: coordinator.liveCaptionText) { _ in
                        if isViewingCurrentCall && !coordinator.liveCaptionText.isEmpty {
                            withAnimation(.easeOut(duration: 0.12)) {
                                proxy.scrollTo("transcript-live-tail", anchor: .bottom)
                            }
                        }
                    }
                    .onChange(of: displayedEntries.count) { _ in
                        if isViewingCurrentCall, let last = displayedEntries.last {
                            withAnimation(.easeOut(duration: 0.12)) {
                                proxy.scrollTo(last.id, anchor: .bottom)
                            }
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.windowBg)
    }

    // MARK: - Automatic Call Summary Card (Collapsible)

    private var callSummaryCard: some View {
        let report = summaryReport
        let isExpanded = coordinator.isSectionExpanded("transcript.summary")
        return VStack(alignment: .leading, spacing: isExpanded ? 6 : 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.16)) {
                    coordinator.toggleSection("transcript.summary")
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(theme.textSecondary)
                        .frame(width: 10)
                    Image(systemName: "sparkles")
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundStyle(Color(red: 0.36, green: 0.34, blue: 0.88))
                    Text(t("전화 내용 자동 요약", "Auto Call Summary"))
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(theme.textPrimary)
                    Spacer()
                    Text(t("1페이지 리포트", "1-Page Report"))
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(Color(red: 0.36, green: 0.34, blue: 0.88))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill(Color(red: 0.36, green: 0.34, blue: 0.88).opacity(theme.isLight ? 0.12 : 0.22)))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded {
            // Key summary bullets
            VStack(alignment: .leading, spacing: 4) {
                ForEach(report.summaryBullets, id: \.self) { bullet in
                    HStack(alignment: .top, spacing: 5) {
                        Text("•")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(theme.accentBlue)
                        Text(bullet)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(theme.textPrimary)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            // Extracted Chips: Schedules & Numbers
            if !report.schedulesAndTimes.isEmpty || !report.numbersAndAmounts.isEmpty {
                Divider().opacity(0.6)
                VStack(alignment: .leading, spacing: 4) {
                    if !report.schedulesAndTimes.isEmpty {
                        highlightLine(
                            icon: "clock.fill",
                            tint: .orange,
                            label: t("시간·일정", "Schedule"),
                            value: report.schedulesAndTimes.joined(separator: " · ")
                        )
                    }
                    if !report.numbersAndAmounts.isEmpty {
                        highlightLine(
                            icon: "number.circle.fill",
                            tint: theme.accentBlue,
                            label: t("숫자·장소", "Details"),
                            value: report.numbersAndAmounts.joined(separator: " · ")
                        )
                    }
                }
            }

            // Requests & Follow-up Actions
            if !report.requestsAndQuestions.isEmpty || !report.actionItems.isEmpty {
                Divider().opacity(0.6)
                VStack(alignment: .leading, spacing: 4) {
                    if !report.requestsAndQuestions.isEmpty {
                        Text(t("요청 · 확인 사항", "Requests & Questions"))
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(Color(red: 0.36, green: 0.34, blue: 0.88))
                        ForEach(report.requestsAndQuestions.prefix(3), id: \.self) { item in
                            Text("↳ \(item)")
                                .font(.system(size: 11.5))
                                .foregroundStyle(theme.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    if !report.actionItems.isEmpty {
                        Text(t("약속 · 후속 조치", "Follow-up Actions"))
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(Color(red: 0.09, green: 0.62, blue: 0.34))
                        ForEach(report.actionItems.prefix(3), id: \.self) { item in
                            Text("✓ \(item)")
                                .font(.system(size: 11.5))
                                .foregroundStyle(theme.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            }
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10.5, style: .continuous)
                .fill(Color(red: 0.36, green: 0.34, blue: 0.88).opacity(theme.isLight ? 0.06 : 0.14))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10.5, style: .continuous)
                .strokeBorder(Color(red: 0.36, green: 0.34, blue: 0.88).opacity(0.32), lineWidth: 1)
        )
    }

    private func highlightLine(icon: String, tint: Color, label: String, value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 10.5, weight: .bold))
                .foregroundStyle(tint)
            Text(label)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(theme.textSecondary)
            Text(value)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(theme.textPrimary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func pageChip(title: String, count: Int, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(title)
                    .font(.system(size: 10.5, weight: .bold))
                if count > 0 {
                    Text("\(count)")
                        .font(.system(size: 10, weight: .bold).monospacedDigit())
                        .padding(.horizontal, 4.5)
                        .padding(.vertical, 0.5)
                        .background(Capsule().fill(selected ? Color.white.opacity(0.24) : theme.controlFill))
                }
            }
            .foregroundStyle(selected ? .white : theme.textPrimary)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Capsule().fill(selected ? theme.accentBlue : theme.controlFill))
            .overlay(Capsule().strokeBorder(selected ? theme.accentBlue : theme.strongBorder, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Save Handlers (.txt 1-Page & .pdf 1-Page)

    private func saveOnePageTextFile() {
        let panel = NSSavePanel()
        panel.title = t("통화 1페이지 요약 리포트 저장 (.txt)", "Save One-Page Call Report (.txt)")
        panel.nameFieldStringValue = CallSummaryEngine.defaultTextName(callNumber: activeRecord.callNumber)
        panel.allowedContentTypes = [.plainText]
        panel.canCreateDirectories = true

        if panel.runModal() == .OK, let url = panel.url {
            let content = coordinator.formattedOnePageReport(for: activeRecord)
            do {
                try content.write(to: url, atomically: true, encoding: .utf8)
                feedbackMessage = t("1페이지 .txt 저장 완료: \(url.lastPathComponent)", "Saved 1-page .txt: \(url.lastPathComponent)")
            } catch {
                feedbackMessage = t("저장 실패: \(error.localizedDescription)", "Save failed: \(error.localizedDescription)")
            }
        }
    }

    private func saveOnePagePDFFile() {
        let panel = NSSavePanel()
        panel.title = t("통화 1페이지 요약 리포트 저장 (.pdf)", "Save One-Page Call Report (.pdf)")
        panel.nameFieldStringValue = CallSummaryEngine.defaultPDFName(callNumber: activeRecord.callNumber)
        panel.allowedContentTypes = [.pdf]
        panel.canCreateDirectories = true

        if panel.runModal() == .OK, let url = panel.url {
            let content = coordinator.formattedOnePageReport(for: activeRecord)
            if Self.renderSinglePageA4PDF(text: content, to: url) {
                feedbackMessage = t("A4 1페이지 PDF 저장 완료: \(url.lastPathComponent)", "Saved 1-page A4 PDF: \(url.lastPathComponent)")
            } else {
                feedbackMessage = t("PDF 생성에 실패했습니다.", "Failed to generate PDF.")
            }
        }
    }

    /// Renders a structured single-call report onto a crisp A4 single-page PDF (auto-fitting font size so one call = one page).
    private static func renderSinglePageA4PDF(text: String, to url: URL) -> Bool {
        var mediaBox = CGRect(x: 0, y: 0, width: 595.0, height: 842.0) // Standard A4 in points
        let margin: CGFloat = 42.0
        let drawRect = CGRect(
            x: margin,
            y: margin,
            width: mediaBox.width - margin * 2,
            height: mediaBox.height - margin * 2
        )

        // Pick largest readable font size (10.5pt down to 7.0pt) that fits the entire call on 1 clean A4 page.
        var chosenAttrString = makePDFAttributedString(text: text, fontSize: 10.5)
        for size in stride(from: 10.5, through: 7.0, by: -0.5) {
            let candidate = makePDFAttributedString(text: text, fontSize: size)
            let framesetter = CTFramesetterCreateWithAttributedString(candidate)
            var fitRange = CFRange(location: 0, length: 0)
            CTFramesetterSuggestFrameSizeWithConstraints(
                framesetter,
                CFRange(location: 0, length: candidate.length),
                nil,
                CGSize(width: drawRect.width, height: drawRect.height),
                &fitRange
            )
            chosenAttrString = candidate
            if fitRange.length >= candidate.length {
                break
            }
        }

        guard let context = CGContext(url as CFURL, mediaBox: &mediaBox, nil) else {
            return false
        }

        let framesetter = CTFramesetterCreateWithAttributedString(chosenAttrString)
        var currentOffset = 0
        let totalLength = chosenAttrString.length

        // Renders 1 page for normal calls (and cleanly paginates only if extraordinarily long past 7pt).
        while currentOffset < totalLength {
            context.beginPDFPage(nil)
            context.setFillColor(NSColor.white.cgColor)
            context.fill(mediaBox)

            let path = CGPath(rect: drawRect, transform: nil)
            let frame = CTFramesetterCreateFrame(
                framesetter,
                CFRange(location: currentOffset, length: 0),
                path,
                nil
            )
            CTFrameDraw(frame, context)
            context.endPDFPage()

            let visible = CTFrameGetVisibleStringRange(frame)
            if visible.length <= 0 { break }
            currentOffset += visible.length
        }

        context.closePDF()
        return true
    }

    private static func makePDFAttributedString(text: String, fontSize: CGFloat) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = max(2.0, fontSize * 0.28)
        let font = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.black,
            .paragraphStyle: paragraph
        ]
        return NSAttributedString(string: text, attributes: attrs)
    }

    private func formatTime(_ date: Date) -> String {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "ko_KR")
        fmt.dateFormat = "HH:mm:ss"
        return fmt.string(from: date)
    }

    private func shortTime(_ date: Date) -> String {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "ko_KR")
        fmt.dateFormat = "HH:mm"
        return fmt.string(from: date)
    }
}
