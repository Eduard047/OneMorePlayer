import Foundation

/// Все тексты берутся из Localizable.xcstrings по ключу.
enum Strings {
#if DEBUG
    /// Самопроверка снимает экраны на всех трёх языках.
    nonisolated(unsafe) static var bundle = Bundle.main
#else
    static let bundle = Bundle.main
#endif
}

func L(_ key: String) -> String { Strings.bundle.localizedString(forKey: key, value: nil, table: nil) }
func L(_ key: String, _ args: CVarArg...) -> String { String(format: L(key), locale: .current, arguments: args) }

/// Язык системы, даже если приложение на него не переведено: для выбора субтитров.
var systemLanguage: String {
    Locale(identifier: Locale.preferredLanguages.first ?? "en").language.languageCode?.identifier ?? "en"
}

/// Десятичный знак и единицы на языке приложения.
var appLocale: Locale { Locale(identifier: Strings.bundle.preferredLocalizations.first ?? "en") }
