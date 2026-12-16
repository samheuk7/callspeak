import Foundation

/// Represents a single phone call as one self-contained page (summary + full two-way dialogue).
public struct CallSessionRecord: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let callNumber: Int
    public let title: String
    public let startedAt: Date
    public let endedAt: Date
    public let entries: [CallTranscriptEntry]

    public init(
        id: UUID = UUID(),
        callNumber: Int,
        title: String,
        startedAt: Date,
        endedAt: Date,
        entries: [CallTranscriptEntry]
    ) {
        self.id = id
        self.callNumber = callNumber
        self.title = title
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.entries = entries
    }

    public var durationSeconds: TimeInterval {
        max(0, endedAt.timeIntervalSince(startedAt))
    }
}

/// Local, privacy-preserving structured call summary generated without sending data to external servers.
public struct CallSummaryReport: Equatable, Sendable {
    public let callTitle: String
    public let startedAt: Date
    public let endedAt: Date
    public let totalUtterances: Int
    public let remoteCount: Int
    public let myCount: Int
    public let summaryBullets: [String]
    public let schedulesAndTimes: [String]
    public let numbersAndAmounts: [String]
    public let requestsAndQuestions: [String]
    public let actionItems: [String]

    public var durationSeconds: TimeInterval {
        max(0, endedAt.timeIntervalSince(startedAt))
    }

    public var hasExtractedHighlights: Bool {
        !schedulesAndTimes.isEmpty ||
        !numbersAndAmounts.isEmpty ||
        !requestsAndQuestions.isEmpty ||
        !actionItems.isEmpty
    }
}

/// Offline Korean/English call analyzer & one-page report formatter.
public enum CallSummaryEngine {
    // MARK: - Summarize a Single Call

    public static func summarize(
        entries: [CallTranscriptEntry],
        callTitle: String? = nil,
        startedAt: Date? = nil,
        endedAt: Date? = nil,
        lang: AppLanguage = .korean
    ) -> CallSummaryReport {
        let sorted = entries.sorted { $0.timestamp < $1.timestamp }
        let start = startedAt ?? sorted.first?.timestamp ?? Date()
        let end = endedAt ?? sorted.last?.timestamp ?? start

        let remoteCount = sorted.filter { $0.speaker == .remote }.count
        let myCount = sorted.filter { $0.speaker == .me }.count

        let resolvedTitle: String
        if let callTitle, !callTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            resolvedTitle = callTitle
        } else {
            resolvedTitle = lang == .english ? "CallSpeak Call" : "CallSpeak 통화"
        }

        var schedules: [String] = []
        var numbers: [String] = []
        var requests: [String] = []
        var actions: [String] = []

        struct ScoredLine {
            let index: Int
            let formatted: String
            let score: Int
        }
        var scoredLines: [ScoredLine] = []

        for (idx, entry) in sorted.enumerated() {
            let cleaned = entry.text
                .replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty else { continue }

            let speakerPrefix = entry.speaker == .remote
                ? (lang == .english ? "[Caller]" : "[상대방]")
                : (lang == .english ? "[Me]" : "[나]")

            // Extract schedules / dates / times
            let foundSchedules = extractMatches(in: cleaned, patterns: schedulePatterns)
            for item in foundSchedules where !schedules.contains(item) {
                schedules.append(item)
            }

            // Extract phone numbers / money / unit numbers / counts
            let foundNumbers = extractMatches(in: cleaned, patterns: numberPatterns)
            for item in foundNumbers where !numbers.contains(item) {
                numbers.append(item)
            }

            // Detect requests / questions
            let isRequest = containsAny(cleaned, keywords: requestKeywords) || cleaned.contains("?")
            if isRequest {
                let bullet = "\(speakerPrefix) \(cleaned)"
                if !requests.contains(bullet) {
                    requests.append(bullet)
                }
            }

            // Detect follow-up actions / promises
            let isAction = containsAny(cleaned, keywords: actionKeywords)
            if isAction {
                let bullet = "\(speakerPrefix) \(cleaned)"
                if !actions.contains(bullet) {
                    actions.append(bullet)
                }
            }

            // Compute extractive importance score
            var score = 0
            if !isPureFiller(cleaned) { score += 3 }
            if cleaned.count >= 12 { score += 2 }
            if !foundSchedules.isEmpty { score += 4 }
            if !foundNumbers.isEmpty { score += 3 }
            if isRequest { score += 4 }
            if isAction { score += 4 }
            if entry.speaker == .remote { score += 1 }

            scoredLines.append(ScoredLine(index: idx, formatted: "\(speakerPrefix) \(cleaned)", score: score))
        }

        // Pick top up to 3-4 representative lines and preserve chronological order
        let topPicked = scoredLines
            .sorted { lhs, rhs in
                if lhs.score != rhs.score { return lhs.score > rhs.score }
                return lhs.index < rhs.index
            }
            .prefix(4)
            .sorted { $0.index < $1.index }
            .map(\.formatted)

        return CallSummaryReport(
            callTitle: resolvedTitle,
            startedAt: start,
            endedAt: end,
            totalUtterances: sorted.count,
            remoteCount: remoteCount,
            myCount: myCount,
            summaryBullets: topPicked,
            schedulesAndTimes: Array(schedules.prefix(8)),
            numbersAndAmounts: Array(numbers.prefix(8)),
            requestsAndQuestions: Array(requests.prefix(5)),
            actionItems: Array(actions.prefix(5))
        )
    }

    // MARK: - Single-Page Structured Plain-Text Report (한 통화 = 한 페이지)

    public static func formatOnePagePlainText(
        entries: [CallTranscriptEntry],
        callTitle: String? = nil,
        startedAt: Date? = nil,
        endedAt: Date? = nil,
        exportedAt: Date = Date(),
        lang: AppLanguage = .korean
    ) -> String {
        let report = summarize(
            entries: entries,
            callTitle: callTitle,
            startedAt: startedAt,
            endedAt: endedAt,
            lang: lang
        )

        let dateFmt = DateFormatter()
        dateFmt.locale = Locale(identifier: lang == .english ? "en_US_POSIX" : "ko_KR")
        dateFmt.dateFormat = "yyyy-MM-dd HH:mm:ss"

        let timeFmt = DateFormatter()
        timeFmt.locale = Locale(identifier: lang == .english ? "en_US_POSIX" : "ko_KR")
        timeFmt.dateFormat = "HH:mm:ss"

        let durationText = formatDuration(report.durationSeconds, lang: lang)
        let en = (lang == .english)

        var lines: [String] = []
        lines.append("============================================================")
        lines.append(en ? "  CallSpeak One-Page Call Report" : "  CallSpeak 통화 기록 · 1페이지 요약 리포트")
        lines.append("============================================================")
        lines.append(en ? "Call        : \(report.callTitle)" : "통화 구분   : \(report.callTitle)")
        lines.append(en
            ? "Time        : \(dateFmt.string(from: report.startedAt)) ~ \(timeFmt.string(from: report.endedAt)) (\(durationText))"
            : "통화 시각   : \(dateFmt.string(from: report.startedAt)) ~ \(timeFmt.string(from: report.endedAt)) (\(durationText))"
        )
        lines.append(en
            ? "Utterances  : \(report.totalUtterances) total (Caller \(report.remoteCount) · Me \(report.myCount))"
            : "총 발화 수  : \(report.totalUtterances)건 (상대방 \(report.remoteCount)건 · 나 \(report.myCount)건)"
        )
        lines.append(en ? "Exported    : \(dateFmt.string(from: exportedAt))" : "저장 시각   : \(dateFmt.string(from: exportedAt))")
        lines.append("")

        // Section 1: Executive Summary
        lines.append(en ? "[ 1. Call Summary ]" : "[ 1. 전화 내용 핵심 요약 ]")
        lines.append("------------------------------------------------------------")
        if report.summaryBullets.isEmpty {
            lines.append(en ? "• No call speech recorded yet." : "• 기록된 통화 내용이 없습니다.")
        } else {
            for bullet in report.summaryBullets {
                lines.append("• \(bullet)")
            }
        }
        lines.append("")

        // Section 2: Key Extracted Info (Schedules, Numbers, Requests, Action Items)
        lines.append(en ? "[ 2. Key Info · Schedules · Action Items ]" : "[ 2. 주요 정보 · 일정 · 요청 · 후속 조치 ]")
        lines.append("------------------------------------------------------------")
        if !report.schedulesAndTimes.isEmpty {
            lines.append((en ? "• Schedules / Times : " : "• 시간 · 일정 : ") + report.schedulesAndTimes.joined(separator: ", "))
        }
        if !report.numbersAndAmounts.isEmpty {
            lines.append((en ? "• Numbers / Amounts : " : "• 숫자 · 연락처 : ") + report.numbersAndAmounts.joined(separator: ", "))
        }
        if !report.requestsAndQuestions.isEmpty {
            lines.append(en ? "• Requests / Questions:" : "• 요청 · 확인 사항:")
            for item in report.requestsAndQuestions {
                lines.append("   - \(item)")
            }
        }
        if !report.actionItems.isEmpty {
            lines.append(en ? "• Follow-up / Actions:" : "• 약속 · 후속 조치:")
            for item in report.actionItems {
                lines.append("   - \(item)")
            }
        }
        if !report.hasExtractedHighlights {
            lines.append(en ? "• No specific schedules, numbers, or action items detected." : "• 별도로 추출된 일정·숫자·후속 조치가 없습니다.")
        }
        lines.append("")

        // Section 3: Full Dialogue Transcript
        lines.append(en ? "[ 3. Full Call Transcript ]" : "[ 3. 전체 대화 내용 ]")
        lines.append("------------------------------------------------------------")
        for entry in entries.sorted(by: { $0.timestamp < $1.timestamp }) {
            let tag: String
            switch entry.speaker {
            case .me:
                tag = en ? "Me · \(entry.outputMode.shortTitle(lang: .english))" : "나 · \(entry.outputMode.title)"
            case .remote:
                tag = en ? "Caller · Live Caption" : "상대방 · 실시간 자막"
            }
            lines.append("[\(timeFmt.string(from: entry.timestamp))] (\(tag))")
            lines.append("  \(entry.text)")
            lines.append("")
        }
        lines.append("============================================================")
        return lines.joined(separator: "\n")
    }

    public static func formatDuration(_ seconds: TimeInterval, lang: AppLanguage) -> String {
        let total = max(0, Int(round(seconds)))
        let mins = total / 60
        let secs = total % 60
        if lang == .english {
            if mins > 0 { return "\(mins)m \(secs)s" }
            return "\(secs)s"
        }
        if mins > 0 { return "\(mins)분 \(secs)초" }
        return "\(secs)초"
    }

    public static func defaultPDFName(date: Date = Date(), callNumber: Int? = nil) -> String {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.dateFormat = "yyyy-MM-dd_HHmmss"
        if let n = callNumber {
            return "CallSpeak_통화\(n)_1페이지요약_\(fmt.string(from: date)).pdf"
        }
        return "CallSpeak_통화요약_\(fmt.string(from: date)).pdf"
    }

    public static func defaultTextName(date: Date = Date(), callNumber: Int? = nil) -> String {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.dateFormat = "yyyy-MM-dd_HHmmss"
        if let n = callNumber {
            return "CallSpeak_통화\(n)_요약기록_\(fmt.string(from: date)).txt"
        }
        return "CallSpeak_통화기록_\(fmt.string(from: date)).txt"
    }

    // MARK: - Keyword & Regex Extractors

    private static let schedulePatterns: [String] = [
        #"(오늘|내일|모레|이번\s?주|다음\s?주|주말)(\s*(오전|오후|아침|점심|저녁|밤))?(\s*([0-9]{1,2}|한|두|세|네|다섯|여섯|일곱|여덟|아홉|열|열한|열두)\s*시(\s*([0-9]{1,2}|반)\s*분?)?(쯤|경)?)?"#,
        #"(오전|오후)\s*([0-9]{1,2}|한|두|세|네|다섯|여섯|일곱|여덟|아홉|열|열한|열두)\s*시(\s*([0-9]{1,2}|반)\s*분?)?(쯤|경)?"#,
        #"[0-9]{1,2}\s*월\s*[0-9]{1,2}\s*일"#,
        #"(월|화|수|목|금|토|일)요일"#,
        #"\b[0-9]{1,2}:[0-9]{2}(\s?[AaPp][Mm])?\b"#,
        #"\b(today|tomorrow|next week|monday|tuesday|wednesday|thursday|friday|saturday|sunday)\b"#
    ]

    private static let numberPatterns: [String] = [
        #"\b01[016789]-?[0-9]{3,4}-?[0-9]{4}\b"#,
        #"\b0[2-6][0-9]?-?[0-9]{3,4}-?[0-9]{4}\b"#,
        #"[0-9,]+(\s?(만|천|억))?\s*원"#,
        #"[0-9]+\s*(동|호|층|개|건|명|분|시간)"#,
        #"(문\s*앞|경비실|택배함|현관)"#,
        #"\$[0-9,]+(\.[0-9]{2})?"#
    ]

    private static let requestKeywords: [String] = [
        "될까요", "괜찮을까요", "가능할까요", "가능한가요", "해주세요", "해 주세요",
        "부탁", "확인해", "알려주세요", "알려 주세요", "주시겠어요", "있을까요",
        "언제", "어디", "어떻게", "무엇", "몇 시",
        "please", "could you", "can you", "would you", "let me know", "is it okay"
    ]

    private static let actionKeywords: [String] = [
        "드리겠습니다", "하겠습니다", "남겨", "보내드리", "보내 드릴", "연락드리",
        "연락 드리", "방문", "도착하면", "도착 예정", "배송", "예약", "접수",
        "처리해", "확인 후", "다시 전화", "문자", "이메일", "전달",
        "will send", "will call", "i will", "i'll", "scheduled", "deliver", "follow up"
    ]

    private static let pureFillerSet: Set<String> = [
        "여보세요", "여보세요?", "네", "네.", "예", "예.", "아 네", "아 예",
        "음", "어", "잠시만요", "hello", "hi", "yes", "yeah", "ok", "okay"
    ]

    private static func isPureFiller(_ text: String) -> Bool {
        let normalized = text.lowercased().trimmingCharacters(in: CharacterSet.punctuationCharacters.union(.whitespacesAndNewlines))
        return normalized.count <= 4 || pureFillerSet.contains(normalized)
    }

    private static func containsAny(_ text: String, keywords: [String]) -> Bool {
        let lower = text.lowercased()
        return keywords.contains { lower.contains($0.lowercased()) }
    }

    private static func extractMatches(in text: String, patterns: [String]) -> [String] {
        var results: [String] = []
        let ns = text as NSString
        let fullRange = NSRange(location: 0, length: ns.length)

        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
                continue
            }
            for match in regex.matches(in: text, options: [], range: fullRange) {
                let raw = ns.substring(with: match.range).trimmingCharacters(in: .whitespacesAndNewlines)
                guard raw.count >= 2 else { continue }
                // Avoid adding a shorter duplicate substring of an already-captured richer match
                if results.contains(where: { $0.contains(raw) }) { continue }
                results.removeAll { raw.contains($0) && raw.count > $0.count }
                results.append(raw)
            }
        }
        return results
    }
}
