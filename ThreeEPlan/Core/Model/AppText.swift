import Foundation

/// UI language used by the trade catalog, the takeoff and the new trade screens.
/// The catalog keeps English and Arabic side by side so every item is always translated.
enum AppLanguage {
    static var isArabic: Bool {
        (Bundle.main.preferredLocalizations.first ?? "en").hasPrefix("ar")
    }
}

/// Picks the Arabic or English text for the current UI language.
func tr(_ english: String, _ arabic: String) -> String {
    AppLanguage.isArabic ? arabic : english
}

/// Formatting shared by the trade screens and exports.
enum Units {
    static func cm(_ meters: Double) -> String { String(Int((meters * 100).rounded())) }
    static func meters(_ value: Double, digits: Int = 2) -> String {
        String(format: "%.\(digits)f", locale: Locale(identifier: "en_US_POSIX"), value)
    }
    static func area(_ value: Double) -> String { meters(value, digits: 2) }
}
