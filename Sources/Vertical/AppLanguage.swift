import Foundation

enum AppLanguage: String, CaseIterable {
    case system, es, en

    static let preference = "verticalInterfaceLanguage"

    static var selected: Self {
        UserDefaults.standard.string(forKey: preference).flatMap(Self.init(rawValue:)) ?? .system
    }

    private static let initialSelection = selected
    static let current = resolve(initialSelection, preferred: Locale.preferredLanguages)

    static func resolve(_ selection: Self, preferred: [String]) -> Self {
        guard selection == .system else { return selection }
        return preferred.lazy.compactMap {
            let code = Locale(identifier: $0).language.languageCode?.identifier ?? ""
            return code == "es" || code == "en" ? Self(rawValue: code) : nil
        }.first ?? .en
    }

    static var locale: Locale {
        initialSelection == .system ? .current : Locale(identifier: current.rawValue)
    }

    private static let bundles: [Self: Bundle] = Dictionary(uniqueKeysWithValues: [Self.en, .es].compactMap { language in
        guard let url = Bundle.main.url(forResource: language.rawValue, withExtension: "lproj"),
              let bundle = Bundle(url: url) else { return nil }
        return (language, bundle)
    })

    static func localized(_ key: String, in language: Self) -> String {
        // An empty, explicit lookup value distinguishes a missing entry from a translation equal to its key.
        if let value = bundles[language]?.localizedString(forKey: key, value: " ", table: nil), value != " " {
            return value
        }
        return bundles[.en]?.localizedString(forKey: key, value: key, table: nil) ?? key
    }
}

func tr(_ key: String, _ arguments: CVarArg...) -> String {
    let value = AppLanguage.localized(key, in: AppLanguage.current)
    return arguments.isEmpty ? value : String(format: value, locale: AppLanguage.locale, arguments: arguments)
}
