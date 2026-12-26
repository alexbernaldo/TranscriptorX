import Foundation

@MainActor
final class LocalizationManager: ObservableObject {
    private let uiLanguageKey = "app_ui_language"
    private let defaults: UserDefaults

    @Published private(set) var appLanguage: AppLanguage

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let stored = defaults.string(forKey: uiLanguageKey)

        // Migration from legacy values ("system", unsupported codes) to explicit app language.
        switch stored {
        case AppLanguage.en.rawValue:
            self.appLanguage = .en
        case AppLanguage.es.rawValue:
            self.appLanguage = .es
        case "system":
            self.appLanguage = Self.languageOfTheMac == "es" ? .es : .en
            defaults.set(self.appLanguage.rawValue, forKey: uiLanguageKey)
        default:
            // English until the wizard asks.
            self.appLanguage = .en
        }
        tellSystem()
    }

    /// `Locale.preferredLanguages` has the one of the app.
    nonisolated static var languageOfTheMac: String? {
        let languages = UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)?["AppleLanguages"] as? [String]
        return languages?.first.map { String($0.prefix(2)).lowercased() }
    }

    var locale: Locale {
        Locale(identifier: appLanguage.localeIdentifier)
    }

    func setLanguage(_ language: AppLanguage) {
        if language != appLanguage { appLanguage = language }
        defaults.set(language.rawValue, forKey: uiLanguageKey)
        tellSystem()
    }

    /// macOS writes the standard menus and panels of the app in the same language, from the next launch.
    private func tellSystem() {
        defaults.set([appLanguage.rawValue], forKey: "AppleLanguages")
    }

}
