/// An sRGB colour with 8-bit channels.
public struct RGBColor: Equatable, Hashable, Sendable {
    public let red: UInt8
    public let green: UInt8
    public let blue: UInt8

    public init(red: UInt8, green: UInt8, blue: UInt8) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    /// Parses `#RRGGBB` or `RRGGBB`; returns `nil` for anything else.
    public init?(hex: String) {
        let digits = hex.hasPrefix("#") ? hex.dropFirst() : Substring(hex)
        guard digits.count == 6, digits.allSatisfy(\.isHexDigit),
              let value = UInt32(digits, radix: 16)
        else { return nil }
        self.init(
            red: UInt8((value >> 16) & 0xFF),
            green: UInt8((value >> 8) & 0xFF),
            blue: UInt8(value & 0xFF)
        )
    }

    public var hex: String {
        let value = (Int(red) << 16) | (Int(green) << 8) | Int(blue)
        let digits = String(value, radix: 16, uppercase: true)
        return "#" + String(repeating: "0", count: 6 - digits.count) + digits
    }
}

/// The dark theme palette, ported from the web frontend's `tailwind.config.js`
/// (`black-1` to `black-5`, `gray-1`, `gray-2`, `blue-1` to `blue-3`, `red-1`,
/// `green-1`, `amber-1`).
public enum ThemeTokens {
    /// `black-1`: page background.
    public static let background = RGBColor(red: 0x0F, green: 0x0F, blue: 0x10)
    /// `black-2`: cards and header.
    public static let surface = RGBColor(red: 0x1A, green: 0x1A, blue: 0x1C)
    /// `black-3`: inputs and raised surfaces.
    public static let raisedSurface = RGBColor(red: 0x22, green: 0x22, blue: 0x24)
    /// `black-4`: borders.
    public static let border = RGBColor(red: 0x27, green: 0x27, blue: 0x2A)
    /// `black-5`: overlays on images.
    public static let overlay = RGBColor(red: 0x05, green: 0x05, blue: 0x06)
    /// `gray-1`: primary text.
    public static let textPrimary = RGBColor(red: 0xF3, green: 0xF4, blue: 0xF6)
    /// `gray-2`: secondary text.
    public static let textSecondary = RGBColor(red: 0x9C, green: 0xA3, blue: 0xAF)
    /// `blue-1`: pressed primary actions.
    public static let primaryPressed = RGBColor(red: 0x25, green: 0x63, blue: 0xEB)
    /// `blue-2`: primary actions.
    public static let primary = RGBColor(red: 0x3B, green: 0x82, blue: 0xF6)
    /// `blue-3`: links and focus rings.
    public static let link = RGBColor(red: 0x60, green: 0xA5, blue: 0xFA)
    /// `red-1`: errors.
    public static let error = RGBColor(red: 0xEF, green: 0x44, blue: 0x44)
    /// `green-1`: success and published state.
    public static let success = RGBColor(red: 0x22, green: 0xC5, blue: 0x5E)
    /// `amber-1`: warnings.
    public static let warning = RGBColor(red: 0xF5, green: 0x9E, blue: 0x0B)

    /// Corner radius of cards (`rounded-xl`, 1rem).
    public static let cornerRadius: Double = 16
}
