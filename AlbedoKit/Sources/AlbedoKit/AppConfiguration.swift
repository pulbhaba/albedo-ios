import Foundation

/// Service endpoints and the OAuth client, read from the app's Info.plist.
///
/// The values come from the `.xcconfig` file of the build configuration
/// (`Config/Debug.xcconfig` or `Config/Release.xcconfig`); the Info.plist only
/// refers to them as `$(AUTH_BASE_URL)`, `$(NOVELS_BASE_URL)` and
/// `$(OAUTH_CLIENT_ID)` and `$(OAUTH_REDIRECT_URI)`.
public struct AppConfiguration: Equatable, Sendable {
    /// Info.plist keys that carry the build-configuration values.
    public enum Key: String, CaseIterable, Sendable {
        case authBaseURL = "AlbedoAuthBaseURL"
        case novelsBaseURL = "AlbedoNovelsBaseURL"
        case oauthClientID = "AlbedoOAuthClientID"
        case oauthRedirectURI = "AlbedoOAuthRedirectURI"
    }

    public enum Error: Swift.Error, Equatable, CustomStringConvertible {
        case missing(Key)
        case unresolved(Key, String)
        case invalidURL(Key, String)
        case insecureURL(Key, String)
        case invalidRedirectURI(String)

        public var description: String {
            switch self {
            case .missing(let key):
                "Info.plist has no \(key.rawValue) value."
            case .unresolved(let key, let value):
                "Info.plist \(key.rawValue) is \(value): the build setting is not defined."
            case .invalidURL(let key, let value):
                "Info.plist \(key.rawValue) is not an http(s) URL with a host: \(value)."
            case .insecureURL(let key, let value):
                "Info.plist \(key.rawValue) must use HTTPS in this build: \(value)."
            case .invalidRedirectURI(let value):
                "Info.plist \(Key.oauthRedirectURI.rawValue) is not a custom-scheme URI: \(value)."
            }
        }
    }

    public let authBaseURL: URL
    public let novelsBaseURL: URL
    public let oauthClientID: String
    /// The redirect URI registered for the public client, such as
    /// `org.akbo.albedo.novels:/oauth2redirect`.
    public let oauthRedirectURI: URL

    /// The custom URL scheme of `oauthRedirectURI`, which the web
    /// authentication session listens for.
    public var oauthRedirectScheme: String {
        oauthRedirectURI.scheme ?? ""
    }

    public init(authBaseURL: URL, novelsBaseURL: URL, oauthClientID: String, oauthRedirectURI: URL) {
        self.authBaseURL = authBaseURL
        self.novelsBaseURL = novelsBaseURL
        self.oauthClientID = oauthClientID
        self.oauthRedirectURI = oauthRedirectURI
    }

    /// Reads and validates the values from an Info.plist dictionary, such as
    /// `Bundle.main.infoDictionary`.
    ///
    /// - Parameter requiresHTTPS: Rejects `http` endpoints. Release builds pass
    ///   `true`; only Debug builds, whose App Transport Security exception allows
    ///   plain HTTP to the local stack, pass `false`.
    public init(infoDictionary: [String: Any], requiresHTTPS: Bool) throws(Error) {
        authBaseURL = try Self.url(.authBaseURL, in: infoDictionary, requiresHTTPS: requiresHTTPS)
        novelsBaseURL = try Self.url(.novelsBaseURL, in: infoDictionary, requiresHTTPS: requiresHTTPS)
        oauthClientID = try Self.string(.oauthClientID, in: infoDictionary)
        oauthRedirectURI = try Self.redirectURI(in: infoDictionary)
    }

    /// A custom-scheme URI (not http or https) without a host, such as
    /// `org.akbo.albedo.novels:/oauth2redirect`.
    private static func redirectURI(in info: [String: Any]) throws(Error) -> URL {
        let value = try string(.oauthRedirectURI, in: info)
        guard let components = URLComponents(string: value),
              let scheme = components.scheme?.lowercased(),
              scheme != "http", scheme != "https", scheme.contains("."),
              components.path.hasPrefix("/"),
              let url = components.url
        else { throw .invalidRedirectURI(value) }
        return url
    }

    private static func string(_ key: Key, in info: [String: Any]) throws(Error) -> String {
        guard let raw = info[key.rawValue] as? String else { throw .missing(key) }
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { throw .missing(key) }
        // An undefined build setting is left as `$(NAME)` in the built Info.plist.
        guard !value.contains("$(") else { throw .unresolved(key, value) }
        return value
    }

    private static func url(_ key: Key, in info: [String: Any], requiresHTTPS: Bool) throws(Error) -> URL {
        let value = try string(key, in: info)
        guard let components = URLComponents(string: value),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host, !host.isEmpty,
              let url = components.url
        else { throw .invalidURL(key, value) }
        guard scheme == "https" || !requiresHTTPS else { throw .insecureURL(key, value) }
        return url
    }
}
