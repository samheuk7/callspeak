import Foundation

/// Persists ONLY user settings and explicitly saved Quick Phrases locally.
/// Privacy rule: arbitrary typed input text is NEVER persisted to disk.
public final class SettingsStore {
    private let defaults: UserDefaults
    private let settingsKey: String
    private let quickPhrasesKey: String
    private let initialLanguageKey: String

    public init(
        defaults: UserDefaults = .standard,
        suitePrefix: String = "com.tb.mactts"
    ) {
        self.defaults = defaults
        self.settingsKey = "\(suitePrefix).settings.v1"
        self.quickPhrasesKey = "\(suitePrefix).quickPhrases.v1"
        self.initialLanguageKey = "\(suitePrefix).initialLanguage"
    }

    public func loadSettings() -> AppSettings {
        var settings: AppSettings
        if let data = defaults.data(forKey: settingsKey),
           let decoded = try? JSONDecoder().decode(AppSettings.self, from: data) {
            settings = decoded
        } else {
            settings = AppSettings()
        }

        // Apply one-shot language selected during installation (e.g., install-macos.sh).
        if let rawLang = defaults.string(forKey: initialLanguageKey),
           let lang = AppLanguage(rawValue: rawLang.lowercased()) {
            settings.appLanguage = lang
            if lang == .english {
                settings.voiceFilter = .englishOnly
                settings.selectedVoiceIdentifier = nil
            } else {
                settings.voiceFilter = .koreanAndEnglish
            }
            defaults.removeObject(forKey: initialLanguageKey)
            saveSettings(settings)
        }
        return settings
    }

    public func saveSettings(_ settings: AppSettings) {
        if let data = try? JSONEncoder().encode(settings) {
            defaults.set(data, forKey: settingsKey)
        }
    }

    public func loadQuickPhrases() -> [QuickPhrase] {
        guard let data = defaults.data(forKey: quickPhrasesKey),
              let decoded = try? JSONDecoder().decode([QuickPhrase].self, from: data) else {
            return []
        }
        return decoded
    }

    public func saveQuickPhrases(_ phrases: [QuickPhrase]) {
        if let data = try? JSONEncoder().encode(phrases) {
            defaults.set(data, forKey: quickPhrasesKey)
        }
    }
}
