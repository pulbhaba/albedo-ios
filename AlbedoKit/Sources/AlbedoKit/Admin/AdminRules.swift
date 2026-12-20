import Foundation

/// A change to one account from its detail screen.
public enum UserChange: Equatable, Hashable, Sendable {
    case role(Role, granted: Bool)
    case enabled(Bool)

    /// Removing the administrator role and disabling an account ask first;
    /// the rest are sent at once.
    public var needsConfirmation: Bool {
        switch self {
        case .role(let role, let granted): role == .admin && !granted
        case .enabled(let enabled): !enabled
        }
    }

    /// Whether the change would alter `user` (a switch set to its current value does not).
    public func changes(_ user: AdminUser) -> Bool {
        switch self {
        case .role(let role, let granted): user.has(role) != granted
        case .enabled(let enabled): user.enabled != enabled
        }
    }
}

/// Shared limits and checks of the administration screens.
public enum AdminRules {
    /// Accounts per `GET /admin/users` page.
    public static let pageSize = 20
    /// The search text the lists send, trimmed.
    public static let maxQuery = 100
    /// The auth service stores at most 1024 characters of a resolution reason.
    public static let maxResolutionReason = 1024

    /// True when the account on screen is the signed-in administrator's own.
    public static func isOwnAccount(_ username: String, signedIn: String?) -> Bool {
        guard let signedIn else { return false }
        return username.caseInsensitiveCompare(signedIn) == .orderedSame
    }

    /// The `409` the auth service answers when a change would leave no enabled administrator.
    public static func isLastAdmin(_ error: ContentError) -> Bool {
        if case .server(409, _) = error { return true }
        return false
    }

    /// Whether a failed write may still have been applied: no answer, an
    /// answer the app could not read, or a server error. The screen then
    /// loads again to show what the service has.
    public static func mayHaveApplied(_ error: APIError) -> Bool {
        switch error {
        case .unreachable, .invalidResponse: true
        case .status(let code, _): code >= 500
        case .signedOut: false
        }
    }

    /// Length in Unicode code points, as the services count.
    public static func length(_ text: String) -> Int {
        text.unicodeScalars.count
    }

    /// Text trimmed of leading and trailing whitespace and line breaks.
    public static func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
