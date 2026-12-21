import AlbedoKit
import CoreText
import SwiftUI
import UIKit

/// The bundled typefaces, as on the web: Literata for reading and Inter for the interface.
///
/// Both are SIL Open Font License 1.1; the licences ship beside the files in `Albedo/Fonts`.
/// Neither has Sinhala glyphs, so Core Text draws Sinhala text with the system Sinhala font.
///
/// The faces are static, so SwiftUI cannot thicken them for the Bold Text accessibility setting
/// itself: `appFont`, `readingFont` and `ReaderTypography` pick the next heavier face instead
/// (`TypefaceWeight.withBoldText`).
enum AppFont {
    enum Family {
        /// Literata: the reader's Serif option, chapter titles and the chapter editor.
        case literata
        /// Inter: the reader's Sans option and the interface.
        case inter
    }

    /// Registers the bundled fonts for this process and uses Inter for navigation bar titles. Call
    /// once at launch. The fonts come from the app bundle in the Xcode build and from the package's
    /// resource bundle in the xtool build, so no Info.plist entry is needed.
    @MainActor
    static func configure() {
        #if SWIFT_PACKAGE
        let bundle = Bundle.module
        #else
        let bundle = Bundle.main
        #endif
        for url in bundle.urls(forResourcesWithExtension: "ttf", subdirectory: nil) ?? [] {
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
        // Read once: bars created after a Bold Text change keep the launch setting until the next launch.
        let boldText = UIAccessibility.isBoldTextEnabled
        let navigationBar = UINavigationBar.appearance()
        navigationBar.titleTextAttributes = [
            .font: uiFont(.inter, weight: .semibold, boldText: boldText, size: 17, relativeTo: .headline)
        ]
        navigationBar.largeTitleTextAttributes = [
            .font: uiFont(.inter, weight: .bold, boldText: boldText, size: 34, relativeTo: .largeTitle)
        ]
    }

    /// The PostScript name of the bundled face for `weight`, one step heavier with Bold Text.
    static func name(_ family: Family, weight: Font.Weight = .regular, boldText: Bool = false) -> String {
        let prefix = family == .literata ? "Literata" : "Inter"
        let face = TypefaceWeight(weight)
        return "\(prefix)-\((boldText ? face.withBoldText : face).styleName)"
    }

    /// The size of each text style at the default Dynamic Type setting (Large).
    private static let sizes: [Font.TextStyle: CGFloat] = [
        .largeTitle: 34, .title: 28, .title2: 22, .title3: 20, .headline: 17, .body: 17,
        .callout: 16, .subheadline: 15, .footnote: 13, .caption: 12, .caption2: 11
    ]

    static func size(of style: Font.TextStyle) -> CGFloat {
        sizes[style] ?? 17
    }

    /// `family` at the size of `style`, scaled with Dynamic Type like the system style.
    static func font(_ family: Family, _ style: Font.TextStyle, weight: Font.Weight, boldText: Bool) -> Font {
        .custom(name(family, weight: weight, boldText: boldText), size: size(of: style), relativeTo: style)
    }

    private static func uiFont(
        _ family: Family, weight: Font.Weight, boldText: Bool, size: CGFloat, relativeTo style: UIFont.TextStyle
    ) -> UIFont {
        let name = name(family, weight: weight, boldText: boldText)
        let font = UIFont(name: name, size: size) ?? .systemFont(ofSize: size)
        return UIFontMetrics(forTextStyle: style).scaledFont(for: font)
    }
}

extension TypefaceWeight {
    /// The bundled weight nearest to a SwiftUI weight.
    init(_ weight: Font.Weight) {
        self = switch weight {
        case .medium: .medium
        case .semibold: .semibold
        case .bold, .heavy, .black: .bold
        default: .regular
        }
    }
}

/// Sets a bundled font, one face heavier when the Bold Text accessibility setting is on.
private struct BundledFont: ViewModifier {
    enum Size {
        case style(Font.TextStyle)
        case fixed(CGFloat)
    }

    let family: AppFont.Family
    let size: Size
    let weight: Font.Weight
    @Environment(\.legibilityWeight) private var legibilityWeight

    func body(content: Content) -> some View {
        let boldText = legibilityWeight == .bold
        return switch size {
        case .style(let style):
            content.font(AppFont.font(family, style, weight: weight, boldText: boldText))
        case .fixed(let points):
            content.font(.custom(AppFont.name(family, weight: weight, boldText: boldText), fixedSize: points))
        }
    }
}

extension View {
    /// Interface text: Inter at the size of `style`, scaled with Dynamic Type like the system style.
    /// `weight` defaults to the style's own weight (semibold for headlines).
    func appFont(_ style: Font.TextStyle, weight: Font.Weight? = nil) -> some View {
        modifier(BundledFont(
            family: .inter, size: .style(style), weight: weight ?? (style == .headline ? .semibold : .regular)
        ))
    }

    /// Reading text: Literata at the size of `style`, scaled with Dynamic Type.
    func readingFont(_ style: Font.TextStyle, weight: Font.Weight = .regular) -> some View {
        modifier(BundledFont(family: .literata, size: .style(style), weight: weight))
    }

    /// Literata at a fixed size, for text that is sized to fit its container.
    func readingFont(fixedSize size: CGFloat, weight: Font.Weight = .regular) -> some View {
        modifier(BundledFont(family: .literata, size: .fixed(size), weight: weight))
    }
}

extension ReaderSettings.FontFamily {
    /// The bundled family for the stored setting: Serif is Literata, Sans is Inter.
    var appFamily: AppFont.Family {
        self == .serif ? .literata : .inter
    }
}
