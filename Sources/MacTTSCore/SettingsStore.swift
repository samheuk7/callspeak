import Foundation

/// Persists ONLY user settings and explicitly saved Quick Phrases locally.
/// Privacy rule: arbitrary typed input text is NEVER persisted to disk.
public final class SettingsStore {
    private let defaults: UserDefaults
    private let settingsKey: String
    private let quickPhrasesKey: String

    public init(
        defaults: UserDefaults = .standard,
        suitePrefix: String = "com.tb.mactts"
    ) {
        self.defaults = defaults
        self.settingsKey = "\(suitePrefix).settings.v1"
        self.quickPhrasesKey = "\(suitePrefix).quickPhrases.v1"
    }

    public func loadSettings() -> AppSettings {
        guard let data = defaults.data(forKey: settingsKey),
              let decoded = try? JSONDecoder().decode(AppSettings.self, from: data) else {
            return AppSettings()
        }
        return decoded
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
