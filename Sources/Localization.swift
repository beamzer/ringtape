import Foundation

/// The app follows the macOS language until the user picks one in the window.
/// The choice is stored under `AppleLanguages`, the same per-app setting that System Settings uses.
enum Language: String, CaseIterable, Identifiable {
    case en, nl
    var id: String { rawValue }

    var name: String {
        switch self {
        case .en: "English"
        case .nl: "Nederlands"
        }
    }

    static var current = Bundle.main.preferredLocalizations.first.flatMap { Language(rawValue: String($0.prefix(2))) } ?? .en

    /// The app's language with the user's own region, so 24-hour clocks and the like are respected.
    var locale: Locale {
        var components = Locale.Components(languageCode: Locale.LanguageCode(rawValue))
        components.region = Locale.current.region
        return Locale(components: components)
    }

    private static let dutch = Bundle.main.path(forResource: "nl", ofType: "lproj").flatMap(Bundle.init(path:))

    fileprivate func translate(_ key: String) -> String {
        switch self {
        case .en: key
        case .nl: Self.dutch?.localizedString(forKey: key, value: key, table: nil) ?? key
        }
    }
}

/// Looks up a text in the current language. The English text is the key; Dutch lives in `nl.lproj`.
func L(_ key: String, _ arguments: CVarArg...) -> String {
    let text = Language.current.translate(key)
    return arguments.isEmpty ? text : String(format: text, arguments: arguments)
}
