import Foundation

/// Why a takedown reason, genre slug or genre name cannot be sent.
public enum ModerationProblem: Equatable, Sendable {
    case reasonRequired
    case reasonTooLong
    case reasonInvisible
    case nameRequired
    case nameTooLong
    case nameInvisible
    case slugRequired
    case slugTooLong
    case slugFormat
}

/// The novels service's moderation rules, checked before sending (the
/// service checks them again).
public enum ModerationRules {
    /// Novels per `GET /moderation/novels` page.
    public static let pageSize = 20
    public static let maxReason = 500
    public static let maxGenreName = 60
    public static let maxSlug = 40

    /// A takedown reason: trimmed, 1–500 characters (code points); line
    /// breaks and tabs are allowed, other hidden characters are not (zero-width
    /// joiners only where the service's joiner rule accepts them).
    public static func reasonProblem(_ reason: String) -> ModerationProblem? {
        let text = AdminRules.trimmed(reason)
        if text.isEmpty { return .reasonRequired }
        if AdminRules.length(text) > maxReason { return .reasonTooLong }
        return HiddenCharacters.contains(text, allowed: ["\n", "\r", "\t"]) ? .reasonInvisible : nil
    }

    /// A genre name as the service stores it: whitespace runs collapsed to one space, trimmed.
    public static func genreName(_ name: String) -> String {
        // By code point, as the service splits: a joiner after a space stays (and is refused).
        var words: [String] = []
        var word = String.UnicodeScalarView()
        for scalar in name.unicodeScalars {
            if scalar.properties.isWhitespace {
                if !word.isEmpty { words.append(String(word)) }
                word = String.UnicodeScalarView()
            } else {
                word.append(scalar)
            }
        }
        if !word.isEmpty { words.append(String(word)) }
        return words.joined(separator: " ")
    }

    /// A genre name: 1–60 characters after collapsing whitespace, no hidden
    /// characters (zero-width joiners only where the joiner rule accepts them,
    /// so Sinhala conjuncts such as "ශ්‍රී" can be written).
    public static func nameProblem(_ name: String) -> ModerationProblem? {
        let text = genreName(name)
        if text.isEmpty { return .nameRequired }
        if AdminRules.length(text) > maxGenreName { return .nameTooLong }
        if HiddenCharacters.contains(text) { return .nameInvisible }
        return nil
    }

    /// A slug: lower-case letters and digits with single hyphens between
    /// words, at most 40 characters, trimmed.
    public static func slugProblem(_ slug: String) -> ModerationProblem? {
        let text = AdminRules.trimmed(slug)
        if text.isEmpty { return .slugRequired }
        if text.unicodeScalars.count > maxSlug { return .slugTooLong }
        let words = text.split(separator: "-", omittingEmptySubsequences: false)
        let valid = words.allSatisfy { word in
            !word.isEmpty && word.unicodeScalars.allSatisfy { ("a"..."z").contains($0) || ("0"..."9").contains($0) }
        }
        return valid ? nil : .slugFormat
    }

    /// The slug suggested for a name, like the web app: accents dropped,
    /// lower case, hyphens between words, at most 40 characters.
    public static func suggestSlug(_ name: String) -> String {
        var slug = ""
        var pendingHyphen = false
        let folded = name.decomposedStringWithCompatibilityMapping.unicodeScalars
            .filter { !isMark($0) }
        for scalar in folded {
            let lower = Character(scalar).lowercased()
            if lower.count == 1, let first = lower.unicodeScalars.first, first.isASCII,
               ("a"..."z").contains(first) || ("0"..."9").contains(first) {
                if pendingHyphen, !slug.isEmpty { slug += "-" }
                pendingHyphen = false
                slug.unicodeScalars.append(first)
            } else {
                pendingHyphen = true
            }
        }
        var cut = String(slug.prefix(maxSlug))
        while cut.hasSuffix("-") { cut.removeLast() }
        return cut
    }

    // MARK: Character classes

    private static func isMark(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .nonspacingMark, .spacingMark, .enclosingMark: true
        default: false
        }
    }
}

/// The novels service's rule for hidden characters in validated text:
/// control, format, surrogate, private-use and unassigned code points and
/// line or paragraph separators are refused. A zero-width joiner or
/// non-joiner is accepted when it is not first and follows a virama (or is a
/// joiner after a non-joiner after a virama), or sits between two visible
/// characters.
enum HiddenCharacters {
    private static let joiner: Unicode.Scalar = "\u{200D}"
    private static let nonJoiner: Unicode.Scalar = "\u{200C}"
    /// Characters outside the C and Z categories that draw nothing.
    private static let fillers: Set<Unicode.Scalar> = [
        "\u{034F}", "\u{115F}", "\u{1160}", "\u{2800}", "\u{3164}", "\u{FFA0}"
    ]

    static func contains(_ text: String, allowed: Set<Unicode.Scalar> = []) -> Bool {
        let scalars = Array(text.unicodeScalars)
        return scalars.indices.contains { index in
            let scalar = scalars[index]
            return isHidden(scalar) && !allowed.contains(scalar) && !isJoining(scalars, index)
        }
    }

    static func isHidden(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .control, .format, .surrogate, .privateUse, .unassigned, .lineSeparator, .paragraphSeparator: true
        default: false
        }
    }

    private static func isJoining(_ scalars: [Unicode.Scalar], _ index: Int) -> Bool {
        let scalar = scalars[index]
        guard scalar == joiner || scalar == nonJoiner, index > 0 else { return false }
        let previous = scalars[index - 1]
        if isVirama(previous) { return true }
        if scalar == joiner, previous == nonJoiner, index >= 2, isVirama(scalars[index - 2]) { return true }
        return isVisible(scalars, index - 1) && isVisible(scalars, index + 1)
    }

    private static func isVirama(_ scalar: Unicode.Scalar) -> Bool {
        scalar.properties.canonicalCombiningClass == .virama
    }

    private static func isVariationSelector(_ scalar: Unicode.Scalar) -> Bool {
        let code = scalar.value
        return (0xFE00...0xFE0F).contains(code) || (0xE0100...0xE01EF).contains(code)
            || (0x180B...0x180D).contains(code) || code == 0x180F
    }

    /// Whether the scalar draws something: not whitespace, hidden, a separator or a filler.
    private static func isVisible(_ scalars: [Unicode.Scalar], _ index: Int) -> Bool {
        guard scalars.indices.contains(index) else { return false }
        let scalar = scalars[index]
        if scalar.properties.isWhitespace || isHidden(scalar) || fillers.contains(scalar) { return false }
        switch scalar.properties.generalCategory {
        case .spaceSeparator, .lineSeparator, .paragraphSeparator: return false
        default: break
        }
        if isVariationSelector(scalar) {
            return index > 0 && !isVariationSelector(scalars[index - 1]) && isVisible(scalars, index - 1)
        }
        return true
    }
}

/// The takedown dialog of a moderated novel.
public struct TakedownDraft: Equatable, Sendable {
    public var reason: String
    /// The novel is already taken down: this changes the reason.
    public let changing: Bool
    /// Shown once the administrator tried to send an invalid reason; it
    /// follows the text from then on.
    public private(set) var problem: ModerationProblem?

    public init(reason: String = "", changing: Bool = false) {
        self.reason = reason
        self.changing = changing
    }

    public mutating func edit(_ text: String) {
        reason = text
        if problem != nil { problem = ModerationRules.reasonProblem(text) }
    }

    /// The trimmed reason to send, or `nil` (with `problem` set) when it is not accepted.
    public mutating func validated() -> String? {
        problem = ModerationRules.reasonProblem(reason)
        return problem == nil ? AdminRules.trimmed(reason) : nil
    }
}
