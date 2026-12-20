@testable import Albedo
import AlbedoKit
import Foundation
import Security
import Testing

/// Answers every request with `204` and no body.
struct NoContentTransport: HTTPTransport {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let url = request.url ?? URL(fileURLWithPath: "/")
        let response = HTTPURLResponse(url: url, statusCode: 204, httpVersion: "HTTP/1.1", headerFields: nil)
        return (Data(), response ?? HTTPURLResponse())
    }
}

extension AppModel.Services {
    static func offline(roles: [String]? = nil) -> AppModel.Services {
        let tokens = roles.map {
            StoredTokens(accessToken: Fixtures.accessToken(roles: $0), refreshToken: "refresh", expiresAt: nil)
        }
        return AppModel.Services(transport: NoContentTransport(), store: InMemoryTokenStore(tokens))
    }
}

@MainActor
struct AppModelTests {
    private let info = Bundle.main.infoDictionary ?? [:]

    @Test(arguments: [
        (["ROLE_USER"], AppArea.novels),
        (["ROLE_EDITOR"], AppArea.myNovels),
        (["ROLE_ADMIN"], AppArea.admin)
    ])
    func landsOnTheFirstAllowedArea(roles: [String], start: AppArea) {
        let model = AppModel(infoDictionary: info, services: .offline(roles: roles))
        #expect(model.session?.username == "ana")
        #expect(model.selectedArea == start)
    }

    @Test func showsOnlyAllowedAreas() {
        let model = AppModel(infoDictionary: info, services: .offline(roles: ["ROLE_USER"]))
        #expect(model.allowedAreas == [.novels, .library, .becomeWriter, .account])
    }

    @Test func aLinkToAnotherAreaShowsTheForbiddenState() throws {
        let model = AppModel(infoDictionary: info, services: .offline(roles: ["ROLE_USER"]))
        model.handle(try #require(URL(string: "org.akbo.albedo.novels:/open/admin")))
        #expect(model.forbiddenArea == .admin)
        #expect(model.selectedArea == .novels)
        model.handle(try #require(URL(string: "org.akbo.albedo.novels:/open/account")))
        #expect(model.forbiddenArea == nil)
        #expect(model.selectedArea == .account)
    }

    @Test func signOutReturnsToTheSignedOutScreen() async {
        let model = AppModel(infoDictionary: info, services: .offline(roles: ["ROLE_USER"]))
        await model.signOut(reason: .passwordChanged)
        for _ in 0..<50 where model.state != .signedOut {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        #expect(model.state == .signedOut)
        #expect(model.notice == .passwordChanged)
    }
}

struct KeychainTokenStoreTests {
    /// Unsigned simulator builds (CI uses `CODE_SIGNING_ALLOWED=NO`) have no
    /// keychain entitlement, and every Keychain call fails with
    /// `errSecMissingEntitlement`; signed builds run the test.
    static var keychainIsAvailable: Bool {
        let probe = KeychainTokenStore(service: "org.akbo.albedo.novels.tests", account: "probe")
        do {
            try probe.save(StoredTokens(accessToken: "probe", refreshToken: nil, expiresAt: nil))
            try probe.clear()
            return true
        } catch let error as KeychainTokenStore.KeychainError {
            return error.status != errSecMissingEntitlement
        } catch {
            return true
        }
    }

    @Test(.enabled(if: keychainIsAvailable, "The test host has no keychain entitlement"))
    func keepsTokensInTheKeychain() throws {
        let store = KeychainTokenStore(service: "org.akbo.albedo.novels.tests", account: UUID().uuidString)
        defer { try? store.clear() }
        let expiry = Date(timeIntervalSince1970: 10)
        let tokens = StoredTokens(accessToken: "access", refreshToken: "refresh", expiresAt: expiry)
        try store.save(tokens)
        #expect(try store.load() == tokens)
        try store.save(StoredTokens(accessToken: "rotated", refreshToken: "refresh-2", expiresAt: nil))
        #expect(try store.load()?.refreshToken == "refresh-2")
        try store.clear()
        #expect(try store.load() == nil)
    }
}
