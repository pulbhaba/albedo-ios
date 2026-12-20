@testable import AlbedoKit
import Foundation
import Testing

struct AppConfigurationTests {
    private let debugInfo: [String: Any] = [
        "AlbedoAuthBaseURL": "http://localhost:8080",
        "AlbedoNovelsBaseURL": "http://localhost:8000",
        "AlbedoOAuthClientID": "albedo-mobile"
    ]

    @Test func readsTheDebugDefaults() throws {
        let configuration = try AppConfiguration(infoDictionary: debugInfo, requiresHTTPS: false)
        #expect(configuration.authBaseURL == URL(string: "http://localhost:8080"))
        #expect(configuration.novelsBaseURL == URL(string: "http://localhost:8000"))
        #expect(configuration.oauthClientID == "albedo-mobile")
    }

    @Test func acceptsHTTPS() throws {
        var info = debugInfo
        info["AlbedoAuthBaseURL"] = "https://auth.example.com"
        let configuration = try AppConfiguration(infoDictionary: info, requiresHTTPS: false)
        #expect(configuration.authBaseURL.host == "auth.example.com")
    }

    @Test(arguments: AppConfiguration.Key.allCases)
    func rejectsAMissingValue(key: AppConfiguration.Key) {
        var info = debugInfo
        info[key.rawValue] = nil
        #expect(throws: AppConfiguration.Error.missing(key)) {
            try AppConfiguration(infoDictionary: info, requiresHTTPS: false)
        }
    }

    @Test func rejectsAnEmptyValue() {
        var info = debugInfo
        info["AlbedoOAuthClientID"] = "  "
        #expect(throws: AppConfiguration.Error.missing(.oauthClientID)) {
            try AppConfiguration(infoDictionary: info, requiresHTTPS: false)
        }
    }

    @Test func rejectsAnUndefinedBuildSetting() {
        var info = debugInfo
        info["AlbedoNovelsBaseURL"] = "$(NOVELS_BASE_URL)"
        #expect(throws: AppConfiguration.Error.unresolved(.novelsBaseURL, "$(NOVELS_BASE_URL)")) {
            try AppConfiguration(infoDictionary: info, requiresHTTPS: false)
        }
    }

    @Test(arguments: ["localhost:8080", "ftp://localhost", "http://", "http:"])
    func rejectsAnInvalidURL(value: String) {
        var info = debugInfo
        info["AlbedoAuthBaseURL"] = value
        #expect(throws: AppConfiguration.Error.invalidURL(.authBaseURL, value)) {
            try AppConfiguration(infoDictionary: info, requiresHTTPS: false)
        }
    }

    @Test func releaseRejectsHTTP() {
        #expect(throws: AppConfiguration.Error.insecureURL(.authBaseURL, "http://localhost:8080")) {
            try AppConfiguration(infoDictionary: debugInfo, requiresHTTPS: true)
        }
        var info = debugInfo
        info["AlbedoAuthBaseURL"] = "https://auth.example.com"
        #expect(throws: AppConfiguration.Error.insecureURL(.novelsBaseURL, "http://localhost:8000")) {
            try AppConfiguration(infoDictionary: info, requiresHTTPS: true)
        }
    }

    @Test func releaseAcceptsHTTPS() throws {
        let info: [String: Any] = [
            "AlbedoAuthBaseURL": "https://auth.example.com",
            "AlbedoNovelsBaseURL": "HTTPS://novels.example.com",
            "AlbedoOAuthClientID": "albedo-mobile"
        ]
        let configuration = try AppConfiguration(infoDictionary: info, requiresHTTPS: true)
        #expect(configuration.novelsBaseURL.host == "novels.example.com")
    }
}
