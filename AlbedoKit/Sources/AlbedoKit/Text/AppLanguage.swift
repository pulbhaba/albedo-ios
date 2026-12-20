import Foundation

/// The language the app shows and the locale it formats numbers and dates
/// with. The app has English and Sinhala; any other device language gets
/// English text, and then numbers and dates follow English too (with the
/// device's region), never the unsupported device language.
public enum AppLanguage {
    /// The app's languages; the first is the fallback.
    public static let supported = ["en", "si"]

    /// The app's language from the bundle's preferred localizations (which
    /// iOS resolves from the device or the per-app language setting), else English.
    public static func code(preferred: [String]) -> String {
        for identifier in preferred {
            let language = baseLanguage(identifier)
            if supported.contains(language) { return language }
        }
        return supported[0]
    }

    /// The formatting locale: the app's language with the device's region
    /// when it has one, for example `en_FR` on a French device.
    public static func locale(language: String, region: String?) -> Locale {
        guard let region, !region.isEmpty else { return Locale(identifier: language) }
        return Locale(identifier: "\(language)_\(region)")
    }

    /// `si` from `si`, `si-LK` or `si_LK`; `en` from `en-GB`.
    static func baseLanguage(_ identifier: String) -> String {
        let base = identifier.split { $0 == "-" || $0 == "_" }.first ?? ""
        return String(base).lowercased()
    }
}
