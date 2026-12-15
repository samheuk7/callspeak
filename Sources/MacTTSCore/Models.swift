import AVFoundation
import CoreAudio
import Foundation

public enum OutputMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case localPreview
    case callTTSOnly
    case callMixedWithMic

    public var id: String { rawValue }

    public var title: String { title(lang: .korean) }
    public func title(lang: AppLanguage) -> String {
        switch self {
        case .localPreview:
            return lang == .english ? "Local Speaker Preview" : "내 스피커로 미리 듣기"
        case .callTTSOnly:
            return lang == .english ? "Call Output (TTS Only)" : "통화 전달 (TTS 전용)"
        case .callMixedWithMic:
            return lang == .english ? "Call Output (Mic + TTS Mix)" : "통화 전달 (마이크 + TTS 혼합)"
        }
    }

    public var shortTitle: String { shortTitle(lang: .korean) }
    public func shortTitle(lang: AppLanguage) -> String {
        switch self {
        case .localPreview:
            return lang == .english ? "Preview" : "미리 듣기"
        case .callTTSOnly:
            return lang == .english ? "TTS Only" : "TTS 전용"
        case .callMixedWithMic:
            return lang == .english ? "Mic + TTS" : "마이크 혼합"
        }
    }

    public var summary: String { summary(lang: .korean) }
    public func summary(lang: AppLanguage) -> String {
        switch self {
        case .localPreview:
            return lang == .english
                ? "Plays only on your speakers or headphones. Audio is not sent to calls."
                : "내 스피커·헤드폰으로만 재생합니다. 통화 상대방에게는 전달되지 않습니다."
        case .callTTSOnly:
            return lang == .english
                ? "Sends only synthesized TTS speech to the virtual microphone (mutes physical mic)."
                : "실제 마이크를 차단하고 TTS 음성만 가상 오디오 장치(통화 마이크)로 전달합니다."
        case .callMixedWithMic:
            return lang == .english
                ? "Mixes your physical microphone and TTS speech together to the virtual call output."
                : "실제 마이크 음성과 TTS 음성을 함께 혼합해 가상 오디오 장치로 전달합니다."
        }
    }

    public var sendsToCall: Bool {
        self != .localPreview
    }

    public var usesRealMicrophone: Bool {
        self == .callMixedWithMic
    }
}

public enum PlaybackStatus: Equatable, Sendable {
    case idle
    case preparing
    case speaking(preview: String, chunkIndex: Int, totalChunks: Int)
    case paused(preview: String)
    case completed
    case deviceInterrupted(String)
    case error(String)

    public var label: String { label(lang: .korean) }
    public func label(lang: AppLanguage) -> String {
        let en = (lang == .english)
        switch self {
        case .idle:
            return en ? "Ready" : "대기 중"
        case .preparing:
            return en ? "Preparing…" : "음성 준비 중…"
        case .speaking(_, let idx, let total):
            if total > 1 {
                return en ? "Speaking (\(idx)/\(total))" : "재생 중 (\(idx)/\(total) 구간)"
            }
            return en ? "Speaking" : "재생 중"
        case .paused:
            return en ? "Paused" : "일시 정지됨"
        case .completed:
            return en ? "Completed" : "재생 완료"
        case .deviceInterrupted(let msg):
            return en ? "Device changed: \(msg)" : "장치 변경으로 중단: \(msg)"
        case .error(let msg):
            return en ? "Error: \(msg)" : "오류: \(msg)"
        }
    }

    public var isSpeaking: Bool {
        if case .speaking = self { return true }
        return false
    }

    public var isPaused: Bool {
        if case .paused = self { return true }
        return false
    }

    public var isActive: Bool {
        switch self {
        case .preparing, .speaking, .paused:
            return true
        default:
            return false
        }
    }
}

public enum VoiceLanguageFilter: String, CaseIterable, Codable, Identifiable, Sendable {
    case koreanAndEnglish
    case koreanOnly
    case englishOnly

    public var id: String { rawValue }

    public var title: String { title(lang: .korean) }
    public func title(lang: AppLanguage) -> String {
        switch self {
        case .koreanAndEnglish: return lang == .english ? "Korean · English" : "한국어 · 영어"
        case .koreanOnly: return lang == .english ? "Korean" : "한국어"
        case .englishOnly: return lang == .english ? "English" : "영어"
        }
    }
}

public enum VoiceQualityTier: Int, Comparable, Codable, Sendable {
    case compactDefault = 1
    case enhanced = 2
    case premium = 3

    public static func < (lhs: VoiceQualityTier, rhs: VoiceQualityTier) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    public var badgeText: String { badgeText(lang: .korean) }
    public func badgeText(lang: AppLanguage) -> String {
        switch self {
        case .compactDefault:
            return lang == .english ? "Default · Offline" : "기본 · 오프라인"
        case .enhanced:
            return lang == .english ? "Enhanced · Offline" : "향상됨 · 오프라인"
        case .premium:
            return lang == .english ? "Premium · Offline" : "프리미엄 · 오프라인"
        }
    }

    public var isHighQualityDownloaded: Bool {
        self == .enhanced || self == .premium
    }
}

public struct VoiceInfo: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let language: String
    public let quality: VoiceQualityTier
    public let isNovelty: Bool

    public init(
        id: String,
        name: String,
        language: String,
        quality: VoiceQualityTier,
        isNovelty: Bool
    ) {
        self.id = id
        self.name = name
        self.language = language
        self.quality = quality
        self.isNovelty = isNovelty
    }

    public var isKorean: Bool {
        language.lowercased().hasPrefix("ko")
    }

    public var isEnglish: Bool {
        language.lowercased().hasPrefix("en")
    }

    public var languageLabel: String { languageLabel(lang: .korean) }
    public func languageLabel(lang: AppLanguage) -> String {
        if lang == .english {
            switch language {
            case "ko-KR": return "Korean (South Korea)"
            case "en-US": return "English (US)"
            case "en-GB": return "English (UK)"
            case "en-AU": return "English (Australia)"
            case "en-IE": return "English (Ireland)"
            case "en-IN": return "English (India)"
            case "en-ZA": return "English (South Africa)"
            default:
                return Locale(identifier: "en_US").localizedString(forIdentifier: language) ?? language
            }
        }
        switch language {
        case "ko-KR": return "한국어 (대한민국)"
        case "en-US": return "영어 (미국)"
        case "en-GB": return "영어 (영국)"
        case "en-AU": return "영어 (호주)"
        case "en-IE": return "영어 (아일랜드)"
        case "en-IN": return "영어 (인도)"
        case "en-ZA": return "영어 (남아공)"
        default:
            return Locale(identifier: "ko_KR").localizedString(forIdentifier: language) ?? language
        }
    }

    public var displayTitle: String { displayTitle(lang: .korean) }
    public func displayTitle(lang: AppLanguage) -> String {
        let noveltyTag = isNovelty ? (lang == .english ? " [Novelty]" : " [특수효과]") : ""
        return "\(name) — \(languageLabel(lang: lang)) (\(quality.badgeText(lang: lang)))\(noveltyTag)"
    }
}

public enum KoreanVoiceAvailability: Equatable, Sendable {
    case missing
    case compactOnly(voices: [String])
    case highQualityInstalled(voices: [String])

    public var title: String { title(lang: .korean) }
    public func title(lang: AppLanguage) -> String {
        let en = (lang == .english)
        switch self {
        case .missing:
            return en ? "No Korean voice installed" : "한국어 음성이 설치되어 있지 않습니다"
        case .compactOnly(let voices):
            return en
                ? "Built-in offline Korean voice ready (\(voices.joined(separator: ", ")))"
                : "기본 오프라인 한국어 음성 사용 가능 (\(voices.joined(separator: ", ")))"
        case .highQualityInstalled(let voices):
            return en
                ? "High-quality offline Korean voice installed (\(voices.joined(separator: ", ")))"
                : "고품질 오프라인 한국어 음성 설치됨 (\(voices.joined(separator: ", ")))"
        }
    }

    public var detail: String { detail(lang: .korean) }
    public func detail(lang: AppLanguage) -> String {
        let en = (lang == .english)
        switch self {
        case .missing:
            return en
                ? "Download a Korean voice in System Settings > Accessibility > Spoken Content for offline playback."
                : "시스템 설정 > 손쉬운 사용 > 읽기 및 말하기(또는 말하기 콘텐츠)에서 한국어 음성을 다운로드해야 합니다. 다운로드 후에는 인터넷 없이 오프라인으로 사용할 수 있습니다."
        case .compactOnly:
            return en
                ? "Works offline right now. For more natural speech, download Enhanced or Premium voices in macOS Accessibility Settings."
                : "현재 기본 내장 음성으로 인터넷 없이 즉시 읽을 수 있습니다. 더 자연스러운 음성이 필요하면 macOS 설정에서 '유나(향상됨)' 또는 '소라(프리미엄)' 음성을 추가 다운로드하세요(다운로드 후 오프라인 사용 가능)."
        case .highQualityInstalled:
            return en
                ? "Enhanced/Premium offline voices are installed locally and ready to use without internet."
                : "향상됨/프리미엄 한국어 음성이 로컬에 설치되어 있어 인터넷 연결 없이 자연스럽게 재생됩니다."
        }
    }
}

public struct AudioDeviceInfo: Identifiable, Hashable, Sendable {
    public let deviceID: AudioDeviceID
    public let uid: String
    public let name: String
    public let inputChannels: Int
    public let outputChannels: Int
    public let transportType: UInt32
    public let isVirtual: Bool
    public let isDefaultOutput: Bool
    public let isDefaultInput: Bool

    public var id: String { uid }

    public init(
        deviceID: AudioDeviceID,
        uid: String,
        name: String,
        inputChannels: Int,
        outputChannels: Int,
        transportType: UInt32,
        isVirtual: Bool,
        isDefaultOutput: Bool,
        isDefaultInput: Bool
    ) {
        self.deviceID = deviceID
        self.uid = uid
        self.name = name
        self.inputChannels = inputChannels
        self.outputChannels = outputChannels
        self.transportType = transportType
        self.isVirtual = isVirtual
        self.isDefaultOutput = isDefaultOutput
        self.isDefaultInput = isDefaultInput
    }

    public var canOutput: Bool { outputChannels > 0 }
    public var canInput: Bool { inputChannels > 0 }
    public var isBidirectionalVirtual: Bool { isVirtual && canInput && canOutput }

    public var isBuiltInSpeaker: Bool {
        let lower = (uid + " " + name).lowercased()
        return transportType == kAudioDeviceTransportTypeBuiltIn && canOutput &&
            (lower.contains("speaker") || lower.contains("스피커"))
    }

    public var isBuiltInMic: Bool {
        let lower = (uid + " " + name).lowercased()
        return transportType == kAudioDeviceTransportTypeBuiltIn && canInput &&
            (lower.contains("mic") || lower.contains("마이크"))
    }

    public var displayLabel: String { displayLabel(lang: .korean) }
    public func displayLabel(lang: AppLanguage) -> String {
        var tags: [String] = []
        if isVirtual { tags.append(lang == .english ? "Virtual" : "가상") }
        if isDefaultOutput && canOutput { tags.append(lang == .english ? "Default Out" : "기본 출력") }
        if isDefaultInput && canInput { tags.append(lang == .english ? "Default In" : "기본 입력") }
        if tags.isEmpty { return name }
        return "\(name) [\(tags.joined(separator: "·"))]"
    }
}

public struct QuickPhrase: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public var title: String
    public var text: String
    public var shortcutSlot: Int? // 1...9 -> Cmd+1 ... Cmd+9

    public init(id: UUID = UUID(), title: String, text: String, shortcutSlot: Int? = nil) {
        self.id = id
        self.title = title
        self.text = text
        self.shortcutSlot = shortcutSlot
    }
}

public struct QueueItem: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let text: String
    public let voiceIdentifier: String?
    public let rate: Float
    public let volume: Float
    public let outputMode: OutputMode
    public let createdAt: Date

    public init(
        id: UUID = UUID(),
        text: String,
        voiceIdentifier: String?,
        rate: Float,
        volume: Float,
        outputMode: OutputMode,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.text = text
        self.voiceIdentifier = voiceIdentifier
        self.rate = rate
        self.volume = volume
        self.outputMode = outputMode
        self.createdAt = createdAt
    }

    public var shortPreview: String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.count <= 42 { return trimmed }
        return String(trimmed.prefix(42)) + "…"
    }
}

public struct CallTranscriptEntry: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let timestamp: Date
    public let text: String
    public let outputMode: OutputMode

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        text: String,
        outputMode: OutputMode
    ) {
        self.id = id
        self.timestamp = timestamp
        self.text = text
        self.outputMode = outputMode
    }
}

public enum CallTranscriptFormatter {
    public static func formatPlainText(entries: [CallTranscriptEntry], exportedAt: Date = Date()) -> String {
        let headerFmt = DateFormatter()
        headerFmt.locale = Locale(identifier: "ko_KR")
        headerFmt.dateFormat = "yyyy-MM-dd HH:mm:ss"

        let timeFmt = DateFormatter()
        timeFmt.locale = Locale(identifier: "ko_KR")
        timeFmt.dateFormat = "HH:mm:ss"

        var lines: [String] = [
            "========================================",
            "CallSpeak 통화 발화 기록",
            "저장 시각: \(headerFmt.string(from: exportedAt))",
            "총 발화 수: \(entries.count)건",
            "========================================",
            ""
        ]

        for entry in entries {
            lines.append("[\(timeFmt.string(from: entry.timestamp))] (\(entry.outputMode.title))")
            lines.append(entry.text)
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }

    public static func defaultFilename(date: Date = Date()) -> String {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.dateFormat = "yyyy-MM-dd_HHmmss"
        return "CallSpeak_통화기록_\(fmt.string(from: date)).txt"
    }
}

public struct FeedbackGuardResult: Equatable, Sendable {
    public let isBlocked: Bool
    public let blockingReason: String?
    public let warnings: [String]

    public init(isBlocked: Bool, blockingReason: String?, warnings: [String]) {
        self.isBlocked = isBlocked
        self.blockingReason = blockingReason
        self.warnings = warnings
    }

    public static let clear = FeedbackGuardResult(isBlocked: false, blockingReason: nil, warnings: [])
}

public enum AppLanguage: String, CaseIterable, Codable, Identifiable, Sendable {
    case korean = "ko"
    case english = "en"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .korean: return "한국어"
        case .english: return "English"
        }
    }
}

public enum AppTextSize: String, CaseIterable, Codable, Identifiable, Sendable {
    case small
    case medium
    case large
    case extraLarge

    public var id: String { rawValue }

    public var title: String { title(lang: .korean) }
    public func title(lang: AppLanguage) -> String {
        switch self {
        case .small: return lang == .english ? "Small" : "작게"
        case .medium: return lang == .english ? "Medium" : "보통"
        case .large: return lang == .english ? "Large" : "크게"
        case .extraLarge: return lang == .english ? "XL" : "아주 크게"
        }
    }

    public var editorFontSize: Double {
        switch self {
        case .small: return 14
        case .medium: return 17
        case .large: return 20
        case .extraLarge: return 24
        }
    }

    public var uiDelta: Double {
        switch self {
        case .small: return -1
        case .medium: return 0
        case .large: return 2
        case .extraLarge: return 4
        }
    }

    public func stepped(by offset: Int) -> AppTextSize {
        let all = Self.allCases
        guard let idx = all.firstIndex(of: self) else { return self }
        let nextIdx = max(0, min(all.count - 1, idx + offset))
        return all[nextIdx]
    }
}

public struct AppSettings: Codable, Equatable, Sendable {
    public var selectedVoiceIdentifier: String?
    public var rate: Float
    public var ttsVolume: Float
    public var micVolume: Float
    public var outputMode: OutputMode
    public var selectedVirtualDeviceUID: String?
    public var selectedMonitorDeviceUID: String?
    public var selectedMicDeviceUID: String?
    public var enableMonitoring: Bool
    public var voiceFilter: VoiceLanguageFilter
    public var showNoveltyVoices: Bool
    public var textSize: AppTextSize
    public var appLanguage: AppLanguage

    public init(
        selectedVoiceIdentifier: String? = nil,
        rate: Float = AVSpeechUtteranceDefaultSpeechRate,
        ttsVolume: Float = 0.9,
        micVolume: Float = 0.85,
        outputMode: OutputMode = .localPreview,
        selectedVirtualDeviceUID: String? = nil,
        selectedMonitorDeviceUID: String? = nil,
        selectedMicDeviceUID: String? = nil,
        enableMonitoring: Bool = true,
        voiceFilter: VoiceLanguageFilter = .koreanAndEnglish,
        showNoveltyVoices: Bool = false,
        textSize: AppTextSize = .medium,
        appLanguage: AppLanguage = .korean
    ) {
        self.selectedVoiceIdentifier = selectedVoiceIdentifier
        self.rate = rate
        self.ttsVolume = ttsVolume
        self.micVolume = micVolume
        self.outputMode = outputMode
        self.selectedVirtualDeviceUID = selectedVirtualDeviceUID
        self.selectedMonitorDeviceUID = selectedMonitorDeviceUID
        self.selectedMicDeviceUID = selectedMicDeviceUID
        self.enableMonitoring = enableMonitoring
        self.voiceFilter = voiceFilter
        self.showNoveltyVoices = showNoveltyVoices
        self.textSize = textSize
        self.appLanguage = appLanguage
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        selectedVoiceIdentifier = try c.decodeIfPresent(String.self, forKey: .selectedVoiceIdentifier)
        rate = try c.decodeIfPresent(Float.self, forKey: .rate) ?? AVSpeechUtteranceDefaultSpeechRate
        ttsVolume = try c.decodeIfPresent(Float.self, forKey: .ttsVolume) ?? 0.9
        micVolume = try c.decodeIfPresent(Float.self, forKey: .micVolume) ?? 0.85
        outputMode = try c.decodeIfPresent(OutputMode.self, forKey: .outputMode) ?? .localPreview
        selectedVirtualDeviceUID = try c.decodeIfPresent(String.self, forKey: .selectedVirtualDeviceUID)
        selectedMonitorDeviceUID = try c.decodeIfPresent(String.self, forKey: .selectedMonitorDeviceUID)
        selectedMicDeviceUID = try c.decodeIfPresent(String.self, forKey: .selectedMicDeviceUID)
        enableMonitoring = try c.decodeIfPresent(Bool.self, forKey: .enableMonitoring) ?? true
        voiceFilter = try c.decodeIfPresent(VoiceLanguageFilter.self, forKey: .voiceFilter) ?? .koreanAndEnglish
        showNoveltyVoices = try c.decodeIfPresent(Bool.self, forKey: .showNoveltyVoices) ?? false
        textSize = try c.decodeIfPresent(AppTextSize.self, forKey: .textSize) ?? .medium
        appLanguage = try c.decodeIfPresent(AppLanguage.self, forKey: .appLanguage) ?? .korean
    }
}
