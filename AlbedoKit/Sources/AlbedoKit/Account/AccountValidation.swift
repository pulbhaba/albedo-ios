import Foundation

/// A message for a form field or the whole form. The app turns each case into
/// localised text; the services' own (English) messages are never shown.
public enum FormMessage: Equatable, Sendable {
    case usernameRequired
    case usernameNotAvailable
    case usernameRule
    case tooLong(maximum: Int)
    /// Account and sign-up: control, line-breaking or invisible formatting
    /// characters in a pen name, first name or last name.
    case invisibleCharacters
    /// Sign-up: the display name must be one line.
    case singleLine
    /// Sign-up: "Enter your email address."
    case emailRequired
    /// Account: the email address cannot be removed.
    case emailCannotBeRemoved
    case emailInvalid
    case emailInUse
    case passwordRule
    case currentPasswordRequired
    case currentPasswordIncorrect
    case passwordChangeBlocked
    /// Sign-up: "Enter your password again."
    case confirmPasswordRequired
    /// Password change: "Enter the new password again."
    case confirmNewPasswordRequired
    case passwordsDoNotMatch
    case accountConflict
    case rateLimited
    case accountServiceUnreachable
    case signUpServiceUnreachable
    case profileSaveFailed
    case passwordChangeFailed
    case registrationFailed
    /// The service refused a new password for another reason (a common or reused password).
    case passwordRefused
    /// The service refused a field value without a reason the app knows.
    case fieldRefused
}

extension FormMessage {
    /// A field refusal (`400`) in the app's own words: the service's message
    /// only picks the case, it is never shown.
    static func refusal(_ message: String, maximum: Int? = nil) -> FormMessage {
        let text = message.lowercased()
        if let maximum, text.contains("at most") || text.contains("too long") || text.contains("characters or fewer") {
            return .tooLong(maximum: maximum)
        }
        if text.contains("control") || text.contains("invisible") || text.contains("formatting character") {
            return .invisibleCharacters
        }
        if text.contains("line break") || text.contains("single line") {
            return .singleLine
        }
        return .fieldRefused
    }
}

/// Field messages plus an optional message for the whole form.
public struct FormErrors<Field: Hashable & Sendable>: Equatable, Sendable {
    public var fields: [Field: FormMessage]
    public var form: FormMessage?

    public init(fields: [Field: FormMessage] = [:], form: FormMessage? = nil) {
        self.fields = fields
        self.form = form
    }

    public var isEmpty: Bool { fields.isEmpty && form == nil }

    public subscript(field: Field) -> FormMessage? {
        fields[field]
    }
}

/// Client-side rules that mirror the auth service (`UsernamePolicy`,
/// `PasswordPolicy`, `AccountFieldPolicy`) and the web app, so most mistakes
/// are reported before a request is sent. The service remains the authority.
public enum AccountRules {
    public static let usernameLength = 3...32
    public static let displayNameMaxLength = 50
    public static let personNameMaxLength = 100
    public static let emailMaxLength = 254
    public static let passwordMinLength = 12
    /// Names that would be ambiguous in URLs, compared ignoring case.
    public static let reservedUsernames: Set<String> = [
        "me", "api", "user", "users", "public", "oauth2", "login", "logout", "null", "undefined"
    ]

    // MARK: Username

    /// 3–32 ASCII letters, digits, `_`, `-` or `.`, starting with a letter or
    /// digit, without `..` and not ending with `.`. Reserved names first.
    public static func validateUsername(_ username: String) -> FormMessage? {
        if username.isEmpty { return .usernameRequired }
        if reservedUsernames.contains(username.lowercased()) { return .usernameNotAvailable }
        return isValidUsernameFormat(username) ? nil : .usernameRule
    }

    static func isValidUsernameFormat(_ username: String) -> Bool {
        let scalars = Array(username.unicodeScalars)
        guard usernameLength.contains(scalars.count), !username.contains("..") else { return false }
        func isAlphanumeric(_ scalar: Unicode.Scalar) -> Bool {
            scalar.isASCII
                && (("a"..."z").contains(scalar) || ("A"..."Z").contains(scalar) || ("0"..."9").contains(scalar))
        }
        func isAllowed(_ scalar: Unicode.Scalar) -> Bool {
            isAlphanumeric(scalar) || scalar == "_" || scalar == "-" || scalar == "."
        }
        guard let first = scalars.first, let last = scalars.last,
              isAlphanumeric(first), isAllowed(last), last != ".",
              scalars.allSatisfy(isAllowed)
        else { return false }
        return true
    }

    // MARK: Password

    /// At least 12 characters with an uppercase letter, a lowercase letter, a
    /// digit and a symbol, and no whitespace.
    public static func validatePassword(_ password: String) -> FormMessage? {
        let scalars = password.unicodeScalars
        let categories = scalars.map(\.properties.generalCategory)
        let onlyLettersAndDigits = categories.allSatisfy { category in
            switch category {
            case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter, .decimalNumber:
                true
            default:
                false
            }
        }
        guard password.utf16.count >= passwordMinLength,
              !scalars.contains(where: isJavaScriptWhitespace),
              categories.contains(.uppercaseLetter),
              categories.contains(.lowercaseLetter),
              categories.contains(.decimalNumber),
              !onlyLettersAndDigits
        else { return .passwordRule }
        return nil
    }

    /// JavaScript's `\s`: Unicode white space and the byte order mark.
    private static func isJavaScriptWhitespace(_ scalar: Unicode.Scalar) -> Bool {
        scalar.properties.isWhitespace || scalar == "\u{FEFF}"
    }

    // MARK: Text fields

    /// Length in Unicode code points, as the service counts it.
    public static func codePointLength(_ value: String) -> Int {
        value.unicodeScalars.count
    }

    /// True when a name (pen name, first or last name) has a hidden
    /// character the services refuse. The shared rule in `HiddenCharacters`:
    /// zero-width joiners are accepted after a virama (Sinhala conjuncts such
    /// as "ශ්‍රී") or between visible characters (emoji sequences); other
    /// control, format, private-use and surrogate characters and line or
    /// paragraph separators are refused; unassigned code points are accepted.
    public static func hasDisallowedCharacter(_ value: String) -> Bool {
        HiddenCharacters.contains(value)
    }

    /// True when an email address has any hidden character, joiners included:
    /// none belongs in an address.
    /// Unlike names, unassigned code points (Cn) are refused too, as the web app does.
    public static func hasHiddenCharacter(inEmail email: String) -> Bool {
        email.unicodeScalars.contains { HiddenCharacters.isHidden($0) || $0.properties.generalCategory == .unassigned }
    }

    static func isValidEmail(_ email: String) -> Bool {
        guard email.utf16.count <= emailMaxLength else { return false }
        let parts = email.split(separator: "@", omittingEmptySubsequences: false)
        return parts.count == 2 && !parts[0].isEmpty && !parts[1].isEmpty
            && !email.unicodeScalars.contains(where: isJavaScriptWhitespace)
            && !hasHiddenCharacter(inEmail: email)
    }

    /// Trims white space by code point: Unicode White_Space plus
    /// U+001C–U+001F, which Java's `String.strip()` also removes. Foundation's
    /// whitespace set would also remove a leading zero-width space; this keeps
    /// it, so the hidden-character checks refuse it as the service does.
    static func trimmed(_ value: String) -> String {
        func isSpace(_ scalar: Unicode.Scalar) -> Bool {
            scalar.properties.isWhitespace || (0x1C...0x1F).contains(scalar.value)
        }
        let scalars = Array(value.unicodeScalars)
        guard let first = scalars.firstIndex(where: { !isSpace($0) }),
              let last = scalars.lastIndex(where: { !isSpace($0) })
        else { return "" }
        var view = String.UnicodeScalarView()
        view.append(contentsOf: scalars[first...last])
        return String(view)
    }
}
