import Foundation

/// Remembers, across app launches, that the next sign-in must show the hosted
/// login form (`prompt=login`).
///
/// The auth service keeps its own browser login session, so without the
/// prompt a sign-in after signing out (or after the session ended) could
/// silently sign the previous account in again. The flag is set when a
/// session ends and cleared after the next successful sign-in.
public struct LoginPrompt: @unchecked Sendable {
    public static let defaultsKey = "org.akbo.albedo.novels.forceLogin"

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// Whether the next authorization request asks for `prompt=login`.
    public var isRequired: Bool {
        defaults.bool(forKey: Self.defaultsKey)
    }

    /// A session ended: the next sign-in shows the login form.
    public func require() {
        defaults.set(true, forKey: Self.defaultsKey)
    }

    /// A sign-in succeeded: later sign-ins may reuse the browser session again.
    public func satisfied() {
        defaults.removeObject(forKey: Self.defaultsKey)
    }

    /// The next authorization request, with `prompt=login` while it is required.
    public func authorizationRequest(configuration: AppConfiguration) -> AuthorizationRequest {
        AuthorizationRequest.make(configuration: configuration, forceLogin: isRequired)
    }
}
