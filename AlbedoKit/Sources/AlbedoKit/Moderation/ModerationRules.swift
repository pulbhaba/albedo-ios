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
            if AdminRules.isServiceWhitespace(scalar) {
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

    /// The service refused the reason (`400 field: reason`): show the app's
    /// own words for it.
    public mutating func refuse(_ problem: ModerationProblem) {
        self.problem = problem
    }

    /// The trimmed reason to send, or `nil` (with `problem` set) when it is not accepted.
    public mutating func validated() -> String? {
        problem = ModerationRules.reasonProblem(reason)
        return problem == nil ? AdminRules.trimmed(reason) : nil
    }
}
