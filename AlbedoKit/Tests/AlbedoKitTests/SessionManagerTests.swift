@testable import AlbedoKit
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing

struct SessionManagerTests {
    private let apiURL = URL(string: "http://localhost:8080/user/me")!

    private func manager(
        _ transport: StubTransport,
        store: InMemoryTokenStore = InMemoryTokenStore()
    ) -> SessionManager {
        SessionManager(configuration: testConfiguration, transport: transport, store: store)
    }

    private func signedInStore(
        access: String = makeAccessToken(marker: "old"),
        refresh: String? = "refresh-1"
    ) -> InMemoryTokenStore {
        InMemoryTokenStore(StoredTokens(
            accessToken: access,
            refreshToken: refresh,
            expiresAt: AccessTokenClaims(jwt: access)?.expiresAt
        ))
    }

    // MARK: Sign-in and restore

    @Test func signInExchangesTheCodeAndStoresTheTokens() async throws {
        let access = makeAccessToken(sub: "ana", name: "Ana", roles: ["ROLE_EDITOR"])
        let transport = StubTransport { _ in response(200, tokenJSON(access: access, refresh: "refresh-1")) }
        let store = InMemoryTokenStore()
        let sessions = manager(transport, store: store)
        let request = AuthorizationRequest(configuration: testConfiguration, pkce: .generate(), state: "s")

        let session = try await sessions.completeSignIn(
            request,
            callback: URL(string: "org.akbo.albedo.novels:/oauth2redirect?code=c1&state=s")!
        )

        #expect(session == Session(username: "ana", displayName: "Ana", roles: [.editor]))
        #expect(formFields(transport.requests[0])["code_verifier"] == request.pkce.verifier)
        #expect(try store.load()?.accessToken == access)
        #expect(try store.load()?.refreshToken == "refresh-1")
    }

    @Test func signInReportsARejectedCode() async {
        let transport = StubTransport { _ in response(400, #"{"error":"invalid_grant"}"#) }
        let sessions = manager(transport)
        let request = AuthorizationRequest(configuration: testConfiguration, pkce: .generate(), state: "s")
        await #expect(throws: SignInError.tokenRequestFailed(.status(400, message: "invalid_grant"))) {
            try await sessions.completeSignIn(
                request,
                callback: URL(string: "org.akbo.albedo.novels:/oauth2redirect?code=c&state=s")!
            )
        }
        #expect(await sessions.session == nil)
    }

    @Test func restoresAStoredSession() async {
        let sessions = manager(StubTransport { _ in response(500) }, store: signedInStore())
        #expect(await sessions.restore()?.username == "reader")
    }

    @Test func discardsAnExpiredSessionWithoutARefreshToken() async throws {
        let store = signedInStore(access: makeAccessToken(exp: Date().addingTimeInterval(-10)), refresh: nil)
        let sessions = manager(StubTransport { _ in response(500) }, store: store)
        #expect(await sessions.restore() == nil)
        #expect(try store.load() == nil)
    }

    // MARK: Refresh

    @Test func attachesTheBearerToken() async throws {
        let access = makeAccessToken(marker: "old")
        let transport = StubTransport { _ in response(200, "{}") }
        let sessions = manager(transport, store: signedInStore(access: access))
        _ = await sessions.restore()
        _ = try await sessions.send(URLRequest(url: apiURL))
        #expect(transport.requests[0].value(forHTTPHeaderField: "Authorization") == "Bearer \(access)")
    }

    @Test func refreshesAnExpiredTokenBeforeTheRequestAndStoresTheRotatedRefreshToken() async throws {
        let expired = makeAccessToken(exp: Date().addingTimeInterval(-60), marker: "old")
        let renewed = makeAccessToken(name: "New pen name", marker: "new")
        let transport = StubTransport { request in
            request.url?.path == "/oauth2/token"
                ? response(200, tokenJSON(access: renewed, refresh: "refresh-2"))
                : response(200, "{}")
        }
        let store = signedInStore(access: expired)
        let sessions = manager(transport, store: store)
        _ = await sessions.restore()

        _ = try await sessions.send(URLRequest(url: apiURL))

        #expect(transport.requests.map(\.url?.path) == ["/oauth2/token", "/user/me"])
        #expect(formFields(transport.requests[0])["refresh_token"] == "refresh-1")
        #expect(transport.requests[1].value(forHTTPHeaderField: "Authorization") == "Bearer \(renewed)")
        #expect(try store.load()?.refreshToken == "refresh-2")
        #expect(await sessions.session?.displayName == "New pen name")
    }

    @Test func concurrentUnauthorizedResponsesShareOneRefresh() async throws {
        let old = makeAccessToken(marker: "old")
        let renewed = makeAccessToken(marker: "new")
        let transport = StubTransport { request in
            if request.url?.path == "/oauth2/token" {
                try await Task.sleep(nanoseconds: 50_000_000)
                return response(200, tokenJSON(access: renewed, refresh: "refresh-2"))
            }
            let authorized = request.value(forHTTPHeaderField: "Authorization") == "Bearer \(renewed)"
            return authorized ? response(200, "{}") : response(401)
        }
        let store = signedInStore(access: old)
        let sessions = manager(transport, store: store)
        _ = await sessions.restore()

        let statuses = try await withThrowingTaskGroup(of: Int.self) { group in
            for _ in 0..<8 {
                group.addTask { try await sessions.send(URLRequest(url: apiURL)).1.statusCode }
            }
            return try await group.reduce(into: [Int]()) { $0.append($1) }
        }

        #expect(statuses == Array(repeating: 200, count: 8))
        #expect(transport.requests(to: "/oauth2/token").count == 1)
        #expect(try store.load()?.refreshToken == "refresh-2")
    }

    @Test func retriesOnlyOnce() async throws {
        let transport = StubTransport { request in
            request.url?.path == "/oauth2/token"
                ? response(200, tokenJSON(access: makeAccessToken(marker: "new"), refresh: "refresh-2"))
                : response(401)
        }
        let sessions = manager(transport, store: signedInStore())
        _ = await sessions.restore()
        let (_, result) = try await sessions.send(URLRequest(url: apiURL))
        #expect(result.statusCode == 401)
        #expect(transport.requests.map(\.url?.path) == ["/user/me", "/oauth2/token", "/user/me"])
    }

    @Test func aRejectedRefreshEndsTheSession() async throws {
        let transport = StubTransport { request in
            request.url?.path == "/oauth2/token" ? response(400, #"{"error":"invalid_grant"}"#) : response(401)
        }
        let store = signedInStore()
        let sessions = manager(transport, store: store)
        _ = await sessions.restore()
        var changes = sessions.changes.makeAsyncIterator()

        await #expect(throws: APIError.signedOut) { try await sessions.send(URLRequest(url: apiURL)) }

        #expect(await sessions.session == nil)
        #expect(try store.load() == nil)
        #expect(await changes.next() == .ended(.expired))
    }

    @Test func aNetworkFailureDuringRefreshKeepsTheSession() async throws {
        let transport = StubTransport { request in
            if request.url?.path == "/oauth2/token" { throw URLError(.notConnectedToInternet) }
            return response(401)
        }
        let sessions = manager(transport, store: signedInStore())
        _ = await sessions.restore()
        await #expect(throws: APIError.unreachable) { try await sessions.send(URLRequest(url: apiURL)) }
        #expect(await sessions.session != nil)
    }

    @Test func explicitRefreshReportsTheNewRoles() async throws {
        let transport = StubTransport { _ in
            response(200, tokenJSON(access: makeAccessToken(roles: ["ROLE_USER", "ROLE_EDITOR"]), refresh: "refresh-2"))
        }
        let sessions = manager(transport, store: signedInStore())
        _ = await sessions.restore()
        let session = try await sessions.refresh()
        #expect(session.roles == [.user, .editor])
    }

    // MARK: Sign-out during a refresh

    /// User A's request triggers a refresh; A signs out while it runs and B
    /// signs in. The refresh finishes with A's rotated tokens afterwards.
    @Test func aRefreshThatOutlivesSignOutIsRevokedAndNeverReused() async throws {
        let tokenA = makeAccessToken(sub: "ana", marker: "a1")
        let rotatedA = makeAccessToken(sub: "ana", marker: "a2")
        let tokenB = makeAccessToken(sub: "ben", marker: "b1")
        let transport = StubTransport { request in
            switch formFields(request)["grant_type"] ?? request.url?.path {
            case "refresh_token":
                try await Task.sleep(nanoseconds: 300_000_000)
                return response(200, tokenJSON(access: rotatedA, refresh: "refresh-a2"))
            case "authorization_code":
                return response(200, tokenJSON(access: tokenB, refresh: "refresh-b1"))
            case "/user/me":
                let bearer = request.value(forHTTPHeaderField: "Authorization")
                return bearer == "Bearer \(tokenB)" ? response(200, "{}") : response(401)
            default:
                return response(204)
            }
        }
        let store = signedInStore(access: tokenA, refresh: "refresh-a1")
        let sessions = manager(transport, store: store)

        let requestA = Task { try await sessions.send(URLRequest(url: apiURL)) }
        try await Task.sleep(nanoseconds: 100_000_000)
        await sessions.signOut()
        let signIn = AuthorizationRequest(configuration: testConfiguration, pkce: .generate(), state: "s")
        try await sessions.completeSignIn(
            signIn,
            callback: URL(string: "org.akbo.albedo.novels:/oauth2redirect?code=b&state=s")!
        )

        await #expect(throws: APIError.signedOut) { try await requestA.value }
        let meBearers = transport.requests(to: "/user/me").map { $0.value(forHTTPHeaderField: "Authorization") }
        #expect(meBearers == ["Bearer \(tokenA)"])
        let revoked = transport.requests(to: "/oauth2/revoke").map { formFields($0)["token"] }
        #expect(revoked.contains("refresh-a2"))
        #expect(try store.load()?.accessToken == tokenB)
        #expect(await sessions.session?.username == "ben")

        // B's own refresh is not blocked by A's detached one.
        _ = try await sessions.send(URLRequest(url: apiURL))
    }

    @Test func aRefreshAfterSignOutWithoutANewSessionIsRevoked() async throws {
        let transport = StubTransport { request in
            if formFields(request)["grant_type"] == "refresh_token" {
                try await Task.sleep(nanoseconds: 200_000_000)
                return response(200, tokenJSON(access: makeAccessToken(marker: "new"), refresh: "refresh-2"))
            }
            return request.url?.path == "/user/me" ? response(401) : response(204)
        }
        let store = signedInStore()
        let sessions = manager(transport, store: store)
        let pending = Task { try await sessions.refresh() }
        try await Task.sleep(nanoseconds: 50_000_000)
        await sessions.signOut()

        await #expect(throws: APIError.signedOut) { try await pending.value }
        #expect(transport.requests(to: "/oauth2/revoke").map { formFields($0)["token"] }.contains("refresh-2"))
        #expect(try store.load() == nil)
        #expect(await sessions.session == nil)
    }

    // MARK: Sign-out

    @Test func signOutLogsOutWithBothTokens() async throws {
        let access = makeAccessToken()
        let transport = StubTransport { _ in response(204) }
        let store = signedInStore(access: access)
        let sessions = manager(transport, store: store)
        _ = await sessions.restore()

        await sessions.signOut()

        #expect(transport.requests.map(\.url?.path) == ["/user/logout"])
        #expect(transport.requests[0].value(forHTTPHeaderField: "Authorization") == "Bearer \(access)")
        #expect(jsonBody(transport.requests[0])["refreshToken"] as? String == "refresh-1")
        #expect(try store.load() == nil)
        #expect(await sessions.session == nil)
    }

    @Test func signOutWithAnExpiredTokenRevokesTheRefreshToken() async throws {
        let transport = StubTransport { _ in response(200) }
        let store = signedInStore(access: makeAccessToken(exp: Date().addingTimeInterval(-5)))
        let sessions = manager(transport, store: store)
        _ = await sessions.restore()

        await sessions.signOut()

        #expect(transport.requests.map(\.url?.path) == ["/oauth2/revoke"])
        #expect(formFields(transport.requests[0])["token"] == "refresh-1")
        #expect(try store.load() == nil)
    }

    @Test func signOutClearsTheSessionEvenWhenTheServerIsUnreachable() async throws {
        let transport = StubTransport { _ in throw URLError(.cannotConnectToHost) }
        let store = signedInStore()
        let sessions = manager(transport, store: store)
        _ = await sessions.restore()
        var changes = sessions.changes.makeAsyncIterator()

        await sessions.signOut(reason: .passwordChanged)

        #expect(transport.requests.map(\.url?.path) == ["/user/logout", "/oauth2/revoke"])
        #expect(try store.load() == nil)
        #expect(await changes.next() == .ended(.passwordChanged))
    }

    @Test func requestsWithoutASessionFail() async {
        let sessions = manager(StubTransport { _ in response(200) })
        await #expect(throws: APIError.signedOut) { try await sessions.send(URLRequest(url: apiURL)) }
    }
}
