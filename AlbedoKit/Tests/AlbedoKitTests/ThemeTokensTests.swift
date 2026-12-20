import Testing
@testable import AlbedoKit

struct ThemeTokensTests {
    @Test func parsesHex() {
        #expect(RGBColor(hex: "#3B82F6") == RGBColor(red: 0x3B, green: 0x82, blue: 0xF6))
        #expect(RGBColor(hex: "0f0f10") == ThemeTokens.background)
    }

    @Test(arguments: ["", "#FFF", "#GGGGGG", "#1234567", "12345", "+12345"])
    func rejectsMalformedHex(value: String) {
        #expect(RGBColor(hex: value) == nil)
    }

    @Test func formatsHexWithLeadingZeros() {
        #expect(ThemeTokens.overlay.hex == "#050506")
        #expect(RGBColor(red: 0, green: 0, blue: 0).hex == "#000000")
    }

    /// The palette from the web frontend's `tailwind.config.js`.
    @Test func matchesTheWebPalette() {
        let palette: [(RGBColor, String)] = [
            (ThemeTokens.background, "#0F0F10"),
            (ThemeTokens.surface, "#1A1A1C"),
            (ThemeTokens.raisedSurface, "#222224"),
            (ThemeTokens.border, "#27272A"),
            (ThemeTokens.overlay, "#050506"),
            (ThemeTokens.textPrimary, "#F3F4F6"),
            (ThemeTokens.textSecondary, "#9CA3AF"),
            (ThemeTokens.primaryPressed, "#2563EB"),
            (ThemeTokens.primary, "#3B82F6"),
            (ThemeTokens.link, "#60A5FA"),
            (ThemeTokens.error, "#EF4444"),
            (ThemeTokens.success, "#22C55E"),
            (ThemeTokens.warning, "#F59E0B")
        ]
        for (color, hex) in palette {
            #expect(color.hex == hex)
        }
    }
}
