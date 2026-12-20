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

    @Test func readerScreensNeedTheReaderRole() {
        var services = AppModel.Services.offline(roles: ["ROLE_EDITOR", "ROLE_ADMIN"])
        services.initialNovelsPath = [.novel(id: "n1"), .chapter(novelId: "n1", chapterId: "c1")]
        let editor = AppModel(infoDictionary: info, services: services)
        #expect(editor.novelsPath.isEmpty)
        #expect(!editor.allowedAreas.contains(.novels))

        var readerServices = AppModel.Services.offline(roles: ["ROLE_USER"])
        readerServices.initialNovelsPath = [.novel(id: "n1")]
        let reader = AppModel(infoDictionary: info, services: readerServices)
        #expect(reader.novelsPath == [.novel(id: "n1")])
        #expect(reader.novels != nil)
    }

    @Test func signOutClosesTheReaderScreens() async {
        var services = AppModel.Services.offline(roles: ["ROLE_USER"])
        services.initialNovelsPath = [.novel(id: "n1")]
        let model = AppModel(infoDictionary: info, services: services)
        await model.signOut()
        for _ in 0..<50 where model.state != .signedOut {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        #expect(model.novelsPath.isEmpty)
    }

    @Test func afterSignOutTheNextSignInShowsTheLoginForm() async throws {
        let suite = "org.akbo.albedo.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var services = AppModel.Services.offline(roles: ["ROLE_USER"])
        services.defaults = defaults
        let model = AppModel(infoDictionary: info, services: services)
        #expect(!model.loginPrompt.isRequired)
        await model.signOut()
        #expect(model.loginPrompt.isRequired)
        // A relaunch keeps asking until a sign-in succeeds.
        services.store = InMemoryTokenStore(nil)
        let relaunched = AppModel(infoDictionary: info, services: services)
        #expect(relaunched.loginPrompt.isRequired)
    }

    @Test func libraryScreensNeedTheReaderRole() async {
        var services = AppModel.Services.offline(roles: ["ROLE_USER"])
        services.initialLibraryPath = [.novel(id: "n1")]
        let model = AppModel(infoDictionary: info, services: services)
        #expect(model.libraryPath == [.novel(id: "n1")])
        model.browseNovels(from: .library)
        #expect(model.libraryPath.isEmpty)
        #expect(model.selectedArea == .novels)

        var editorServices = AppModel.Services.offline(roles: ["ROLE_EDITOR"])
        editorServices.initialLibraryPath = [.novel(id: "n1")]
        let editor = AppModel(infoDictionary: info, services: editorServices)
        #expect(editor.libraryPath.isEmpty)
        #expect(!editor.allowedAreas.contains(.library))
    }

    @Test func adminScreensOpenOnlyForAdministrators() async {
        var services = AppModel.Services.offline(roles: ["ROLE_ADMIN"])
        services.initialAdminPath = [.users, .user(username: "nila")]
        let model = AppModel(infoDictionary: info, services: services)
        #expect(model.adminPath == [.users, .user(username: "nila")])
        // `204` from the writer request list is an explicit empty list.
        await model.refreshPendingRequests()
        let pending = model.pendingRequests.count
        #expect(pending == 0)

        var readerServices = AppModel.Services.offline(roles: ["ROLE_USER"])
        readerServices.initialAdminPath = [.users]
        let reader = AppModel(infoDictionary: info, services: readerServices)
        #expect(reader.adminPath.isEmpty)
        await reader.refreshPendingRequests()
        #expect(reader.pendingRequests.count == nil)
    }

    @Test func aConfirmedRoleChangeReloadsThePendingCount() async {
        let services = AppModel.Services(
            transport: PendingRequestsTransport(),
            store: InMemoryTokenStore(StoredTokens(
                accessToken: Fixtures.accessToken(roles: ["ROLE_ADMIN"]), refreshToken: "refresh", expiresAt: nil
            ))
        )
        let model = AppModel(infoDictionary: info, services: services)
        #expect(model.pendingRequests.count == nil)
        let nila = AdminUser(username: "nila", roles: ["ROLE_USER", "ROLE_EDITOR"])
        model.adminUserChanged(nila, change: .role(.editor, granted: true))
        for _ in 0..<50 where model.pendingRequests.count == nil {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        #expect(model.pendingRequests.count == 1)
        #expect(model.confirmedUsers.since(0) == [nila])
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

/// Answers the token endpoint with `status` and everything else with `204`.
struct TokenStatusTransport: HTTPTransport {
    let status: Int

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let url = request.url ?? URL(fileURLWithPath: "/")
        let code = url.path == "/oauth2/token" ? status : 204
        let response = HTTPURLResponse(url: url, statusCode: code, httpVersion: "HTTP/1.1", headerFields: nil)
        return (Data(#"{"error":"invalid_grant"}"#.utf8), response ?? HTTPURLResponse())
    }
}

@MainActor
struct RestoreTests {
    private let info = Bundle.main.infoDictionary ?? [:]

    @Test func anExpiredSessionWhoseRefreshIsRejectedStartsSignedOut() async {
        let expired = StoredTokens(
            accessToken: Fixtures.accessToken(roles: ["ROLE_USER"], expiresIn: -60),
            refreshToken: "revoked",
            expiresAt: Date().addingTimeInterval(-60)
        )
        let services = AppModel.Services(
            transport: TokenStatusTransport(status: 400),
            store: InMemoryTokenStore(expired)
        )
        let model = AppModel(infoDictionary: info, services: services)
        #expect(model.state == .restoring)
        for _ in 0..<100 where model.state == .restoring {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        #expect(model.state == .signedOut)
        #expect(model.notice == .sessionExpired)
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

/// Answers the writer request list with one pending request.
struct PendingRequestsTransport: HTTPTransport {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let url = request.url ?? URL(fileURLWithPath: "/")
        let body = url.path == "/admin/promotions"
            ? #"[{"id":1,"username":"nila","status":"PENDING"}]"#
            : ""
        let status = body.isEmpty ? 204 : 200
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)
        return (Data(body.utf8), response ?? HTTPURLResponse())
    }
}
