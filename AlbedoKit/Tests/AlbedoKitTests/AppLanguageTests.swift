@testable import AlbedoKit
import Foundation
import Testing

struct AppLanguageTests {
    @Test(arguments: [
        (["si"], "si"), (["si-LK"], "si"), (["si_LK", "en"], "si"),
        (["en-GB"], "en"), (["fr"], "en"), (["fr", "si"], "si"), ([], "en")
    ])
    func followsTheBundleWithEnglishFallback(preferred: [String], expected: String) {
        #expect(AppLanguage.code(preferred: preferred) == expected)
    }

    @Test func formatsInTheAppLanguageWithTheDeviceRegion() {
        let english = AppLanguage.locale(language: "en", region: "FR")
        #expect(english.identifier == "en_FR")
        #expect(AppLanguage.locale(language: "si", region: nil).identifier == "si")
        // A French device with the app in English shows English month names, not French ones.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        let date = calendar.date(from: DateComponents(year: 2026, month: 1, day: 15)) ?? Date()
        var style = Date.FormatStyle.dateTime.month(.wide)
        style.timeZone = calendar.timeZone
        #expect(date.formatted(style.locale(english)) == "January")
        #expect(date.formatted(style.locale(Locale(identifier: "fr_FR"))) != "January")
    }
}
