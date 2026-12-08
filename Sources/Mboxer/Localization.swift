import Foundation

/// Translations live in Resources/Localization/<lang>.lproj/Localizable.strings (CONTRIBUTING.md › Translating).
/// SwiftUI literals (`Text("Open")`, `Button`, `.help`) are looked up on their own; a `String` that reaches the screen
/// is made with `String(localized:)`, or comes in through a `String.LocalizationValue` parameter.
extension String {
    /// Localized, with plurals agreeing: `String(inflecting: "^[\(n) message](inflect: true)")` → "3 messages", "3 messaggi".
    init(inflecting value: String.LocalizationValue) {
        self = String(AttributedString(localized: value).characters)
    }
}

/// The app's own language (Settings › General), as System Settings › Language & Region › Applications sets it.
enum AppLanguage {
    static let key = "AppleLanguages"

    /// The languages Mboxer ships, as codes ("en", "it").
    static var available: [String] { Bundle.main.localizations.filter { $0 != "Base" }.sorted() }

    /// The language picked for Mboxer, "" when it follows the Mac.
    static var chosen: String {
        get { UserDefaults.standard.persistentDomain(forName: Bundle.main.bundleIdentifier ?? "")?[key].flatMap { ($0 as? [String])?.first } ?? "" }
        set {
            if newValue.isEmpty { UserDefaults.standard.removeObject(forKey: key) } else { UserDefaults.standard.set([newValue], forKey: key) }
        }
    }

    /// The language Mboxer shows when it follows the Mac: the first of the Mac's languages that Mboxer ships.
    static var system: String {
        let mac = UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)?[key] as? [String] ?? []
        return Bundle.preferredLocalizations(from: available, forPreferences: mac).first ?? "en"
    }

    /// "Italiano": a language's name in itself.
    static func name(_ code: String) -> String {
        Locale(identifier: code).localizedString(forLanguageCode: code)?.localizedCapitalized ?? code
    }
}
