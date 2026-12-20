import Foundation

/// The roles the services grant. They are independent: none implies another.
public enum Role: String, CaseIterable, Comparable, Sendable {
    case user = "ROLE_USER"
    case editor = "ROLE_EDITOR"
    case admin = "ROLE_ADMIN"

    public static func < (lhs: Role, rhs: Role) -> Bool {
        allCases.firstIndex(of: lhs)! < allCases.firstIndex(of: rhs)!
    }
}

/// The claims the app reads from an access token. The signature is not
/// checked: the services verify the token, the app only shows what it says.
public struct AccessTokenClaims: Equatable, Sendable {
    /// `sub`: the username.
    public let subject: String?
    /// `name`: the pen name, or the username when there is none.
    public let name: String?
    /// `roles` (or `authorities`): every role string, known or not.
    public let roles: [String]
    /// `exp`.
    public let expiresAt: Date?

    /// Decodes the payload of a JWT; `nil` when it is not one.
    public init?(jwt: String) {
        let parts = jwt.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3,
              let data = Base64URL.decode(parts[1]),
              let payload = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        subject = (payload["sub"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        name = payload["name"] as? String
        roles = Self.roles(payload["roles"] ?? payload["authorities"])
        expiresAt = (payload["exp"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) }
    }

    /// An array of strings, or (on older tokens) one string separated by
    /// spaces or commas, of which only `ROLE_` values count.
    static func roles(_ raw: Any?) -> [String] {
        if let array = raw as? [Any] {
            return array.compactMap { $0 as? String }.filter { !$0.isEmpty }
        }
        if let text = raw as? String {
            return text
                .split { $0 == "," || $0.isWhitespace }
                .map(String.init)
                .filter { $0.hasPrefix("ROLE_") }
        }
        return []
    }
}

/// Who is signed in, as the access token describes them.
public struct Session: Equatable, Sendable {
    public let username: String
    /// The pen name, else the username.
    public let displayName: String
    public let roles: Set<Role>

    public init(username: String, displayName: String, roles: Set<Role>) {
        self.username = username
        self.displayName = displayName
        self.roles = roles
    }

    /// `nil` when the token is not a JWT with a subject.
    public init?(accessToken: String) {
        guard let claims = AccessTokenClaims(jwt: accessToken), let subject = claims.subject else { return nil }
        let name = claims.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.init(
            username: subject,
            displayName: name.isEmpty ? subject : name,
            roles: Set(claims.roles.compactMap(Role.init(rawValue:)))
        )
    }

    public func has(_ role: Role) -> Bool {
        roles.contains(role)
    }
}
