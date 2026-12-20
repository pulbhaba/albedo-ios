import AlbedoKit
import Foundation

extension Locale {
    /// The app's language (English or Sinhala, from the device or the per-app
    /// language in Settings) with the device's region. Numbers and dates use
    /// it, so a device in an unsupported language gets English formatting
    /// with its English text.
    static let app = AppLanguage.locale(
        language: AppLanguage.code(preferred: Bundle.main.preferredLocalizations),
        region: Locale.current.region?.identifier
    )
}
