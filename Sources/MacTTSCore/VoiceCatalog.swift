import AVFoundation
import Foundation

public struct VoiceCatalog {
    public init() {}

    /// Queries currently installed voices on this Mac via AVSpeechSynthesisVoice.speechVoices().
    public func installedKoreanAndEnglishVoices(includeNovelty: Bool = false) -> [VoiceInfo] {
        let all = AVSpeechSynthesisVoice.speechVoices()
        var mapped: [VoiceInfo] = all.compactMap { voice in
            let lang = voice.language
            guard lang.lowercased().hasPrefix("ko") || lang.lowercased().hasPrefix("en") else {
                return nil
            }
            let isNovelty: Bool
            if #available(macOS 14.0, *) {
                isNovelty = voice.voiceTraits.contains(.isNoveltyVoice)
            } else {
                isNovelty = false
            }
            if isNovelty && !includeNovelty {
                return nil
            }
            let tier: VoiceQualityTier
            switch voice.quality {
            case .premium:
                tier = .premium
            case .enhanced:
                tier = .enhanced
            default:
                tier = .compactDefault
            }
            return VoiceInfo(
                id: voice.identifier,
                name: voice.name,
                language: lang,
                quality: tier,
                isNovelty: isNovelty
            )
        }

        mapped.sort { lhs, rhs in
            if lhs.isKorean != rhs.isKorean { return lhs.isKorean }
            if lhs.isNovelty != rhs.isNovelty { return !lhs.isNovelty }
            if lhs.quality != rhs.quality { return lhs.quality > rhs.quality }
            if lhs.language != rhs.language {
                if lhs.language == "ko-KR" { return true }
                if rhs.language == "ko-KR" { return false }
                if lhs.language == "en-US" { return true }
                if rhs.language == "en-US" { return false }
                return lhs.language < rhs.language
            }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }

        return mapped
    }

    public func koreanAvailability(from voices: [VoiceInfo]) -> KoreanVoiceAvailability {
        let koVoices = voices.filter { $0.isKorean && !$0.isNovelty }
        if koVoices.isEmpty {
            return .missing
        }
        let highQuality = koVoices.filter { $0.quality.isHighQualityDownloaded }
        if !highQuality.isEmpty {
            return .highQualityInstalled(voices: highQuality.map(\.name))
        }
        return .compactOnly(voices: koVoices.map(\.name))
    }

    public func preferredDefaultVoice(from voices: [VoiceInfo]) -> VoiceInfo? {
        if let koHigh = voices.first(where: { $0.isKorean && !$0.isNovelty && $0.quality.isHighQualityDownloaded }) {
            return koHigh
        }
        if let ko = voices.first(where: { $0.isKorean && !$0.isNovelty }) {
            return ko
        }
        if let enUS = voices.first(where: { $0.language == "en-US" && !$0.isNovelty }) {
            return enUS
        }
        return voices.first
    }

    public func resolveAVVoice(identifier: String?, fallbackText: String) -> AVSpeechSynthesisVoice? {
        if let identifier, let exact = AVSpeechSynthesisVoice(identifier: identifier) {
            return exact
        }
        let containsHangul = fallbackText.unicodeScalars.contains { scalar in
            (0xAC00...0xD7A3).contains(scalar.value) || (0x3131...0x318E).contains(scalar.value)
        }
        let preferredLang = containsHangul ? "ko-KR" : "en-US"
        return AVSpeechSynthesisVoice(language: preferredLang) ?? AVSpeechSynthesisVoice.speechVoices().first
    }
}
