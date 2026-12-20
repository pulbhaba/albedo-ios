import AlbedoKit
import Foundation
import Testing
@testable import Albedo

/// Checks the Info.plist that the Debug build configuration produces. The tests
/// run inside the app, so `Bundle.main` is the built app.
@MainActor
struct BuildConfigurationTests {
    private let info = Bundle.main.infoDictionary ?? [:]

    @Test func pointsAtTheLocalStack() throws {
        let configuration = try AppConfiguration(infoDictionary: info)
        #expect(configuration.authBaseURL == URL(string: "http://localhost:8080"))
        #expect(configuration.novelsBaseURL == URL(string: "http://localhost:8000"))
        #expect(configuration.oauthClientID == "albedo-mobile")
    }

    @Test func allowsPlainHTTPOnlyToLocalHosts() throws {
        let ats = try #require(info["NSAppTransportSecurity"] as? [String: Any])
        #expect(ats["NSAllowsLocalNetworking"] as? Bool == true)
        #expect(ats["NSAllowsArbitraryLoads"] == nil)
    }

    @Test func usesTheRegisteredBundleIdentifier() {
        #expect(Bundle.main.bundleIdentifier == "org.akbo.albedo.novels")
    }

    @Test func startsSignedOut() {
        let model = AppModel(infoDictionary: info)
        #expect(model.state == .signedOut)
    }

    @Test func reportsAMissingConfiguration() {
        let model = AppModel(infoDictionary: [:])
        #expect(model.state == .misconfigured(AppConfiguration.Error.missing(.authBaseURL).description))
    }
}
