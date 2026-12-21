import AlbedoKit
import CoreText
import SwiftUI
import UIKit

/// The bundled typefaces, as on the web: Literata for reading and Inter for the interface.
///
/// Both are SIL Open Font License 1.1; the licences ship beside the files in `Albedo/Fonts`.
/// Neither has Sinhala glyphs, so Core Text draws Sinhala text with the system Sinhala font.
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
        let navigationBar = UINavigationBar.appearance()
        navigationBar.titleTextAttributes = [.font: uiFont(.inter, weight: .semibold, size: 17, relativeTo: .headline)]
        navigationBar.largeTitleTextAttributes = [
            .font: uiFont(.inter, weight: .bold, size: 34, relativeTo: .largeTitle)
        ]
    }

    /// The PostScript name of the bundled face nearest to `weight`.
    static func name(_ family: Family, weight: Font.Weight = .regular, italic: Bool = false) -> String {
        let prefix = family == .literata ? "Literata" : "Inter"
        if italic && family == .literata { return "\(prefix)-Italic" }
        let style = switch weight {
        case .medium: "Medium"
        case .semibold: "SemiBold"
        case .bold, .heavy, .black: "Bold"
        default: "Regular"
        }
        return "\(prefix)-\(style)"
    }

    /// The size of each text style at the default Dynamic Type setting (Large).
    static func size(of style: Font.TextStyle) -> CGFloat {
        switch style {
        case .largeTitle: 34
        case .title: 28
        case .title2: 22
        case .title3: 20
        case .headline, .body: 17
        case .callout: 16
        case .subheadline: 15
        case .footnote: 13
        case .caption: 12
        case .caption2: 11
        default: 17
        }
    }

    private static func uiFont(
        _ family: Family, weight: Font.Weight, size: CGFloat, relativeTo style: UIFont.TextStyle
    ) -> UIFont {
        let font = UIFont(name: name(family, weight: weight), size: size) ?? .systemFont(ofSize: size)
        return UIFontMetrics(forTextStyle: style).scaledFont(for: font)
    }
}

extension Font {
    /// Interface text: Inter at the size of `style`, scaled with Dynamic Type like the system style.
    /// `weight` defaults to the style's own weight (semibold for headlines).
    static func app(_ style: TextStyle, weight: Weight? = nil) -> Font {
        custom(style, family: .inter, weight: weight ?? (style == .headline ? .semibold : .regular))
    }

    /// Reading text: Literata at the size of `style`, scaled with Dynamic Type.
    static func reading(_ style: TextStyle, weight: Weight = .regular) -> Font {
        custom(style, family: .literata, weight: weight)
    }

    /// Literata at a fixed size, for text that is sized to fit its container.
    static func reading(fixedSize size: CGFloat, weight: Weight = .regular) -> Font {
        .custom(AppFont.name(.literata, weight: weight), fixedSize: size)
    }

    private static func custom(_ style: TextStyle, family: AppFont.Family, weight: Weight) -> Font {
        .custom(AppFont.name(family, weight: weight), size: AppFont.size(of: style), relativeTo: style)
    }
}

extension ReaderSettings.FontFamily {
    /// The bundled family for the stored setting: Serif is Literata, Sans is Inter.
    var appFamily: AppFont.Family {
        self == .serif ? .literata : .inter
    }
}
