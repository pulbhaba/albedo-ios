import Foundation

/// A message for a form field or the whole form. The app turns each case into
/// localised text; `server` text is shown as the service wrote it.
public enum FormMessage: Equatable, Sendable {
    case usernameRequired
    case usernameNotAvailable
    case usernameRule
    case tooLong(maximum: Int)
    /// Account: control, line-breaking or invisible formatting characters.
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
    case server(String)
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

    /// True when the text has a character the service refuses in a one-line
    /// name: control characters, line or paragraph separators, or format
    /// characters (bidi controls, zero-width spaces, BOM). A zero-width joiner
    /// is allowed between two visible characters, so emoji sequences work.
    public static func hasDisallowedCharacter(_ value: String) -> Bool {
        let scalars = Array(value.unicodeScalars)
        func isFormat(_ scalar: Unicode.Scalar) -> Bool {
            scalar.properties.generalCategory == .format
        }
        return scalars.indices.contains { index in
            let scalar = scalars[index]
            switch scalar.properties.generalCategory {
            case .control, .lineSeparator, .paragraphSeparator, .surrogate:
                return true
            case .format:
                let isJoinerBetweenVisible = scalar == "\u{200D}" && index > 0 && index < scalars.count - 1
                    && !isFormat(scalars[index - 1]) && !isFormat(scalars[index + 1])
                return !isJoinerBetweenVisible
            default:
                return false
            }
        }
    }

    static func isValidEmail(_ email: String) -> Bool {
        guard email.utf16.count <= emailMaxLength else { return false }
        let parts = email.split(separator: "@", omittingEmptySubsequences: false)
        return parts.count == 2 && !parts[0].isEmpty && !parts[1].isEmpty
            && !email.unicodeScalars.contains(where: isJavaScriptWhitespace)
    }

    static func trimmed(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
