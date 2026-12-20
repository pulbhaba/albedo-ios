import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The scopes the app asks for. Never `openid`: OIDC is not enabled on the
/// auth service, and a session granted `openid` cannot use the refresh grant.
public let oauthScope = "read write"

/// Why sign-in did not complete.
public enum SignInError: Error, Equatable, Sendable {
    /// The redirect did not carry the `state` this attempt sent.
    case stateMismatch
    /// The callback is not the configured redirect URI.
    case unexpectedRedirect
    /// The redirect had neither a code nor an OAuth error.
    case missingCode
    /// The auth service refused the request (`error` and `error_description`).
    case authorizationFailed(String)
    /// The code exchange failed.
    case tokenRequestFailed(APIError)
    /// The token response had no usable access token.
    case invalidToken
}

/// One authorization attempt: the URL to open in the browser and the values
/// needed to finish it.
public struct AuthorizationRequest: Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible,
    CustomReflectable {
    public let url: URL
    public let state: String
    public let pkce: PKCE
    public let redirectURI: URL
    /// The request asks the auth service to show its login form even when the
    /// browser is still signed in (`prompt=login`).
    public let forcesLogin: Bool

    /// `forceLogin` adds `prompt=login`, so after a sign-out the hosted login
    /// form shows (to sign in as someone else) instead of the previous
    /// account being signed in again without a prompt.
    public init(configuration: AppConfiguration, pkce: PKCE, state: String, forceLogin: Bool = false) {
        self.state = state
        self.pkce = pkce
        forcesLogin = forceLogin
        redirectURI = configuration.oauthRedirectURI
        var parameters = [
            ("response_type", "code"),
            ("client_id", configuration.oauthClientID),
            ("redirect_uri", configuration.oauthRedirectURI.absoluteString),
            ("scope", oauthScope),
            ("code_challenge", pkce.challenge),
            ("code_challenge_method", PKCE.challengeMethod),
            ("state", state)
        ]
        if forceLogin {
            parameters.append(("prompt", "login"))
        }
        let query = FormEncoding.encode(parameters)
        let base = configuration.authBaseURL.appending(apiPath: "/oauth2/authorize")
        url = URL(string: base.absoluteString + "?" + query) ?? base
    }

    /// A new attempt with a fresh verifier and `state`.
    public static func make(configuration: AppConfiguration, forceLogin: Bool = false) -> AuthorizationRequest {
        var generator = SystemRandomNumberGenerator()
        return AuthorizationRequest(
            configuration: configuration,
            pkce: .generate(using: &generator),
            state: PKCE.randomToken(byteCount: 16, using: &generator),
            forceLogin: forceLogin
        )
    }

    /// The authorization code from the redirect, after checking that it is
    /// the configured redirect URI and carries this attempt's `state`.
    public func code(from callback: URL) throws(SignInError) -> String {
        guard Self.isSameRedirect(callback, redirectURI) else { throw .unexpectedRedirect }
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? {
            items.first { $0.name == name }?.value
        }
        guard value("state") == state else { throw .stateMismatch }
        if let error = value("error") {
            throw .authorizationFailed(value("error_description") ?? error)
        }
        guard let code = value("code"), !code.isEmpty else { throw .missingCode }
        return code
    }

    /// Compares scheme and path, accepting `scheme:/path` and
    /// `scheme://path/` as the same redirect: the auth service answers errors
    /// in the second form.
    static func isSameRedirect(_ callback: URL, _ redirect: URL) -> Bool {
        func parts(_ url: URL) -> (String, String) {
            let location = ((url.host ?? "") + "/" + url.path)
                .split(separator: "/", omittingEmptySubsequences: true)
                .joined(separator: "/")
            return ((url.scheme ?? "").lowercased(), location)
        }
        return parts(callback) == parts(redirect)
    }

    public var description: String {
        "AuthorizationRequest(\(redirectURI.absoluteString), state: <redacted>, verifier: <redacted>)"
    }

    public var debugDescription: String { description }

    public var customMirror: Mirror {
        Mirror(self, children: [])
    }
}

/// Builds the OAuth requests of the public client: no secret and no Basic
/// authentication, only `client_id`.
public struct OAuthRequests: Sendable {
    public let configuration: AppConfiguration

    public init(configuration: AppConfiguration) {
        self.configuration = configuration
    }

    var tokenURL: URL { configuration.authBaseURL.appending(apiPath: "/oauth2/token") }
    var revokeURL: URL { configuration.authBaseURL.appending(apiPath: "/oauth2/revoke") }
    var logoutURL: URL { configuration.authBaseURL.appending(apiPath: "/user/logout") }

    public func codeExchange(code: String, request: AuthorizationRequest) -> URLRequest {
        .formPost(tokenURL, [
            ("grant_type", "authorization_code"),
            ("code", code),
            ("redirect_uri", request.redirectURI.absoluteString),
            ("client_id", configuration.oauthClientID),
            ("code_verifier", request.pkce.verifier)
        ])
    }

    public func refresh(refreshToken: String) -> URLRequest {
        .formPost(tokenURL, [
            ("grant_type", "refresh_token"),
            ("refresh_token", refreshToken),
            ("client_id", configuration.oauthClientID)
        ])
    }

    public func revoke(refreshToken: String) -> URLRequest {
        .formPost(revokeURL, [
            ("token", refreshToken),
            ("token_type_hint", "refresh_token"),
            ("client_id", configuration.oauthClientID)
        ])
    }

    /// `POST /user/logout`: revokes the access token it is sent with and the
    /// given refresh token.
    public func logout(accessToken: String, refreshToken: String?) -> URLRequest {
        struct Body: Encodable {
            let refreshToken: String?
        }
        // A plain struct always encodes.
        var request = (try? URLRequest.json("POST", logoutURL, body: Body(refreshToken: refreshToken)))
            ?? URLRequest.json("POST", logoutURL)
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        return request
    }

    /// True for the endpoints that must never trigger a refresh or retry.
    func isSessionEndpoint(_ url: URL?) -> Bool {
        guard let url else { return false }
        return [tokenURL, revokeURL, logoutURL].contains { $0.absoluteString == url.absoluteString }
    }
}

/// The token endpoint's answer.
public struct TokenResponse: Decodable, Equatable, Sendable, CustomStringConvertible,
    CustomDebugStringConvertible, CustomReflectable {
    public let accessToken: String
    public let refreshToken: String?
    public let expiresIn: Int?

    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case refreshToken = "refresh_token"
        case expiresIn = "expires_in"
    }

    public init(accessToken: String, refreshToken: String?, expiresIn: Int?) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresIn = expiresIn
    }

    public var description: String {
        "TokenResponse(<redacted>, expiresIn: \(expiresIn.map(String.init) ?? "none"))"
    }

    public var debugDescription: String { description }

    public var customMirror: Mirror {
        Mirror(self, children: [])
    }
}
