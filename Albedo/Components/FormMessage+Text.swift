import AlbedoKit
import Foundation

extension FormMessage {
    /// The message in the app's language. The services' own text is never shown.
    var text: String {
        switch self {
        case .usernameRequired:
            String(localized: "Choose a username.")
        case .usernameNotAvailable:
            String(localized: "This username is not available.")
        case .usernameRule:
            String(localized: """
                Username must be 3 to 32 characters of ASCII letters, digits, '_', '-' or '.', start with a letter \
                or digit, and not contain '..' or end with '.'.
                """)
        case .tooLong(let maximum):
            String(localized: "Use at most \(maximum) characters.", locale: .app)
        case .invisibleCharacters:
            String(localized: """
                Remove line breaks and invisible formatting characters (such as direction marks or zero-width spaces).
                """)
        case .singleLine:
            String(localized: "Use a single line of text.")
        case .emailRequired:
            String(localized: "Enter your email address.")
        case .emailCannotBeRemoved:
            String(localized: "Enter your email address. It cannot be removed.")
        case .emailInvalid:
            String(localized: "Enter a valid email address.")
        case .emailInUse:
            String(localized: "This email address is already used by another account.")
        case .passwordRule:
            String(localized: """
                Use at least 12 characters with an uppercase letter, \
                a lowercase letter, a digit, and a symbol.
                """)
        case .currentPasswordRequired:
            String(localized: "Enter your current password.")
        case .currentPasswordIncorrect:
            String(localized: "Current password is incorrect. Repeated failed attempts can lock your account.")
        case .passwordChangeBlocked:
            String(localized: """
                Your account cannot change its password right now. It may be locked after too many failed attempts; \
                try again later or ask an administrator.
                """)
        case .confirmPasswordRequired:
            String(localized: "Enter your password again.")
        case .confirmNewPasswordRequired:
            String(localized: "Enter the new password again.")
        case .passwordsDoNotMatch:
            String(localized: "The passwords do not match.")
        case .accountConflict:
            String(localized: "An account with this username or email address already exists.")
        case .rateLimited:
            String(localized: "Too many attempts from this network. Wait a minute and try again.")
        case .accountServiceUnreachable:
            String(localized: "Could not reach the account service. Check your connection and try again.")
        case .signUpServiceUnreachable:
            String(localized: "Could not reach the sign-up service. Check your connection and try again.")
        case .profileSaveFailed:
            String(localized: "Could not save your profile. Please try again.")
        case .passwordChangeFailed:
            String(localized: "Could not change your password. Please try again.")
        case .registrationFailed:
            String(localized: "Could not create your account. Please try again.")
        case .passwordRefused:
            String(localized: "This password is not accepted. Choose a different one.")
        case .fieldRefused:
            String(localized: "This value was not accepted. Check it and try again.")
        }
    }
}

extension Role {
    var label: String {
        switch self {
        case .user: String(localized: "Reader")
        case .editor: String(localized: "Writer")
        case .admin: String(localized: "Administrator")
        }
    }
}

extension AppArea {
    var title: String {
        switch self {
        case .novels: String(localized: "Novels")
        case .library: String(localized: "Library")
        case .myNovels: String(localized: "My novels")
        case .admin: String(localized: "Admin")
        case .becomeWriter: String(localized: "Become a writer")
        case .account: String(localized: "Account")
        }
    }

    var systemImage: String {
        switch self {
        case .novels: "books.vertical"
        case .library: "bookmark"
        case .myNovels: "square.and.pencil"
        case .admin: "shield.lefthalf.filled"
        case .becomeWriter: "pencil.and.outline"
        case .account: "person.crop.circle"
        }
    }
}
