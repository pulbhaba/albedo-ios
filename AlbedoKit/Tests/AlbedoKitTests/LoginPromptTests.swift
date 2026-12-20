@testable import AlbedoKit
import Foundation
import Testing

struct LoginPromptTests {
    private func makeDefaults() throws -> UserDefaults {
        let suite = "org.akbo.albedo.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    private func prompt(_ request: AuthorizationRequest) -> String? {
        URLComponents(url: request.url, resolvingAgainstBaseURL: false)?.queryItems?
            .first { $0.name == "prompt" }?.value
    }

    @Test func aFirstSignInUsesTheBrowserSession() throws {
        let flag = LoginPrompt(defaults: try makeDefaults())
        #expect(!flag.isRequired)
        #expect(prompt(flag.authorizationRequest(configuration: testConfiguration)) == nil)
    }

    @Test func afterASessionEndsTheNextSignInShowsTheLoginForm() throws {
        let flag = LoginPrompt(defaults: try makeDefaults())
        flag.require()
        #expect(prompt(flag.authorizationRequest(configuration: testConfiguration)) == "login")
        // A cancelled or failed sign-in keeps asking.
        #expect(prompt(flag.authorizationRequest(configuration: testConfiguration)) == "login")
        flag.satisfied()
        #expect(prompt(flag.authorizationRequest(configuration: testConfiguration)) == nil)
    }

    @Test func survivesARestart() throws {
        let defaults = try makeDefaults()
        LoginPrompt(defaults: defaults).require()
        // A new instance over the same storage, as after relaunching the app.
        #expect(LoginPrompt(defaults: defaults).isRequired)
        LoginPrompt(defaults: defaults).satisfied()
        #expect(!LoginPrompt(defaults: defaults).isRequired)
    }
}
