import Foundation

/// Все тексты берутся из Localizable.xcstrings по ключу.
func L(_ key: String) -> String { NSLocalizedString(key, comment: "") }
func L(_ key: String, _ args: CVarArg...) -> String { String(format: L(key), arguments: args) }
