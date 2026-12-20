import AlbedoKit
import SwiftUI

extension Color {
    init(_ rgb: RGBColor) {
        self.init(
            .sRGB,
            red: Double(rgb.red) / 255,
            green: Double(rgb.green) / 255,
            blue: Double(rgb.blue) / 255
        )
    }

    /// The dark theme palette; see `ThemeTokens` for each colour's role.
    enum Theme {
        static let background = Color(ThemeTokens.background)
        static let surface = Color(ThemeTokens.surface)
        static let raisedSurface = Color(ThemeTokens.raisedSurface)
        static let border = Color(ThemeTokens.border)
        static let overlay = Color(ThemeTokens.overlay)
        static let textPrimary = Color(ThemeTokens.textPrimary)
        static let textSecondary = Color(ThemeTokens.textSecondary)
        static let primaryPressed = Color(ThemeTokens.primaryPressed)
        static let primary = Color(ThemeTokens.primary)
        static let link = Color(ThemeTokens.link)
        static let error = Color(ThemeTokens.error)
        static let success = Color(ThemeTokens.success)
        static let warning = Color(ThemeTokens.warning)
    }
}
