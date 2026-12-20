import AuthenticationServices
import SwiftUI

/// Opens the hosted sign-in page and returns the redirect URL.
@MainActor
protocol WebAuthenticator {
    /// Throws `CancellationError` when the user closes the sign-in sheet.
    func authenticate(url: URL, callbackScheme: String) async throws -> URL
}

/// `ASWebAuthenticationSession` through SwiftUI's `WebAuthenticationSession`,
/// with an ephemeral browser session: the hosted login keeps a session
/// cookie, and without this a sign-in after sign-out would skip the form.
struct SystemWebAuthenticator: WebAuthenticator {
    let session: WebAuthenticationSession

    func authenticate(url: URL, callbackScheme: String) async throws -> URL {
        do {
            return try await session.authenticate(
                using: url,
                callbackURLScheme: callbackScheme,
                preferredBrowserSession: .ephemeral
            )
        } catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin {
            throw CancellationError()
        }
    }
}
