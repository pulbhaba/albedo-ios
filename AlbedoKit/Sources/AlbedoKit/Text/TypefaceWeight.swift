/// The weights bundled for the app's typefaces (Literata and Inter: 400, 500, 600 and 700).
public enum TypefaceWeight: Int, CaseIterable, Sendable {
    case regular = 400
    case medium = 500
    case semibold = 600
    case bold = 700

    /// The nearest bundled weight to a CSS-style weight (100–900).
    public init(nearest value: Int) {
        self = Self.allCases.min { abs($0.rawValue - value) < abs($1.rawValue - value) } ?? .regular
    }

    /// The weight to draw with when the Bold Text accessibility setting is on: about one named
    /// weight heavier, as the system fonts do, never lighter and never past the heaviest face.
    public var withBoldText: TypefaceWeight {
        switch self {
        case .regular, .medium: .semibold
        case .semibold, .bold: .bold
        }
    }

    /// The style part of the bundled fonts' PostScript names, such as `Inter-SemiBold`.
    public var styleName: String {
        switch self {
        case .regular: "Regular"
        case .medium: "Medium"
        case .semibold: "SemiBold"
        case .bold: "Bold"
        }
    }
}
