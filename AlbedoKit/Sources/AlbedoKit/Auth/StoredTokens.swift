import Foundation

/// The tokens of the signed-in session, as the token store keeps them.
///
/// `description` and `debugDescription` never include the tokens, so an
/// accidental `print` or log line cannot leak them.
public struct StoredTokens: Codable, Equatable, Sendable, CustomStringConvertible,
    CustomDebugStringConvertible, CustomReflectable {
    public var accessToken: String
    public var refreshToken: String?
    /// When the access token expires: its `exp` claim, else `expires_in`.
    public var expiresAt: Date?

    public init(accessToken: String, refreshToken: String?, expiresAt: Date?) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresAt = expiresAt
    }

    /// Tokens from a token response. A response without a refresh token keeps
    /// `previousRefreshToken`; normally refresh tokens rotate and the response
    /// carries the new one.
    public init(response: TokenResponse, previousRefreshToken: String? = nil, now: Date) {
        accessToken = response.accessToken
        refreshToken = response.refreshToken ?? previousRefreshToken
        if let exp = AccessTokenClaims(jwt: response.accessToken)?.expiresAt {
            expiresAt = exp
        } else if let seconds = response.expiresIn {
            expiresAt = now.addingTimeInterval(TimeInterval(seconds))
        } else {
            expiresAt = nil
        }
    }

    public func isExpired(at now: Date, leeway: TimeInterval = 0) -> Bool {
        guard let expiresAt else { return false }
        return expiresAt.timeIntervalSince(now) <= leeway
    }

    public var description: String {
        "StoredTokens(<redacted>, refreshToken: \(refreshToken == nil ? "none" : "<redacted>"))"
    }

    public var debugDescription: String { description }

    public var customMirror: Mirror {
        Mirror(self, children: [])
    }
}

/// Keeps the session's tokens between launches. The app's implementation is
/// the Keychain; tests use `InMemoryTokenStore`.
public protocol TokenStore: Sendable {
    func load() throws -> StoredTokens?
    func save(_ tokens: StoredTokens) throws
    func clear() throws
}

public final class InMemoryTokenStore: TokenStore, @unchecked Sendable {
    private let lock = NSLock()
    private var tokens: StoredTokens?

    public init(_ tokens: StoredTokens? = nil) {
        self.tokens = tokens
    }

    public func load() throws -> StoredTokens? {
        lock.withLock { tokens }
    }

    public func save(_ tokens: StoredTokens) throws {
        lock.withLock { self.tokens = tokens }
    }

    public func clear() throws {
        lock.withLock { tokens = nil }
    }
}
