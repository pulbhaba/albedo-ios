import Foundation

/// How the reader shows chapter text, kept on the device.
public struct ReaderSettings: Codable, Equatable, Sendable {
    public enum Theme: String, CaseIterable, Codable, Sendable {
        case dark, light, sepia
    }

    public enum FontFamily: String, CaseIterable, Codable, Sendable {
        case serif, sans
    }

    public enum LineSpacing: String, CaseIterable, Codable, Sendable {
        case compact, normal, relaxed

        /// Line height as a multiple of the text size, as on the web.
        public var lineHeight: Double {
            switch self {
            case .compact: 1.5
            case .normal: 1.75
            case .relaxed: 2
            }
        }
    }

    /// Body text sizes in points.
    public static let fontSizes: [Int] = [16, 18, 20, 22, 24, 26]
    public static let standard = ReaderSettings()
    /// The key the app stores the settings under.
    public static let storageKey = "albedo.reader.settings"

    public var fontSize: Int
    public var fontFamily: FontFamily
    public var lineSpacing: LineSpacing
    public var theme: Theme

    public init(
        fontSize: Int = 20,
        fontFamily: FontFamily = .serif,
        lineSpacing: LineSpacing = .normal,
        theme: Theme = .dark
    ) {
        self.fontSize = Self.fontSizes.contains(fontSize) ? fontSize : 20
        self.fontFamily = fontFamily
        self.lineSpacing = lineSpacing
        self.theme = theme
    }

    enum CodingKeys: String, CodingKey {
        case fontSize, fontFamily, lineSpacing, theme
    }

    /// Reads stored settings; any missing or invalid value takes its default.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            fontSize: ((try? container.decodeIfPresent(Int.self, forKey: .fontSize)) ?? nil) ?? 20,
            fontFamily: ((try? container.decodeIfPresent(FontFamily.self, forKey: .fontFamily)) ?? nil) ?? .serif,
            lineSpacing: ((try? container.decodeIfPresent(LineSpacing.self, forKey: .lineSpacing)) ?? nil) ?? .normal,
            theme: ((try? container.decodeIfPresent(Theme.self, forKey: .theme)) ?? nil) ?? .dark
        )
    }

    /// Settings from stored bytes; the defaults when there are none or they cannot be read.
    public static func load(from data: Data?) -> ReaderSettings {
        guard let data, let settings = try? JSONDecoder().decode(ReaderSettings.self, from: data) else {
            return .standard
        }
        return settings
    }

    public func encoded() -> Data {
        (try? JSONEncoder().encode(self)) ?? Data()
    }

    /// One step up (`+1`) or down (`-1`) the size scale, stopping at its ends.
    public func steppingFontSize(_ direction: Int) -> ReaderSettings {
        let sizes = Self.fontSizes
        let index = sizes.firstIndex(of: fontSize) ?? sizes.firstIndex(of: 20) ?? 0
        var next = self
        next.fontSize = sizes[min(max(index + (direction > 0 ? 1 : -1), 0), sizes.count - 1)]
        return next
    }

    public var canIncreaseFontSize: Bool { fontSize < (Self.fontSizes.last ?? fontSize) }
    public var canDecreaseFontSize: Bool { fontSize > (Self.fontSizes.first ?? fontSize) }
}

/// The reader's colours per theme, from the web app's `READER_THEMES`.
public struct ReaderPalette: Equatable, Sendable {
    public let background: RGBColor
    public let text: RGBColor
    public let muted: RGBColor
    public let border: RGBColor
    public let surface: RGBColor

    public static func of(_ theme: ReaderSettings.Theme) -> ReaderPalette {
        switch theme {
        case .dark:
            ReaderPalette(hex: "#1A1A1C", "#E5E7EB", "#9CA3AF", "#2E2E33", "#222224")
        case .light:
            ReaderPalette(hex: "#FBFBF9", "#1F2328", "#5B6169", "#E2E2DE", "#F1F1EE")
        case .sepia:
            ReaderPalette(hex: "#F4ECD8", "#3B2F1E", "#6E5C43", "#DCCDAA", "#EBE0C5")
        }
    }

    private init(hex background: String, _ text: String, _ muted: String, _ border: String, _ surface: String) {
        let black = RGBColor(red: 0, green: 0, blue: 0)
        self.background = RGBColor(hex: background) ?? black
        self.text = RGBColor(hex: text) ?? black
        self.muted = RGBColor(hex: muted) ?? black
        self.border = RGBColor(hex: border) ?? black
        self.surface = RGBColor(hex: surface) ?? black
    }

    /// Whether the palette is dark, for the status bar and system controls.
    public var isDark: Bool {
        (Int(background.red) + Int(background.green) + Int(background.blue)) < 3 * 128
    }
}
