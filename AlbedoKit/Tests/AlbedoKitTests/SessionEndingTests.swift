@testable import AlbedoKit
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing

/// Records each `sessionEnding` call with whether tokens were still stored then.
private final class EndingRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var calls: [Bool] = []

    func record(_ tokensStored: Bool) {
        lock.withLock { calls.append(tokensStored) }
    }

    var recorded: [Bool] {
        lock.withLock { calls }
    }
}

/// A store whose saved session cannot be read back.
private struct UnreadableTokenStore: TokenStore {
    struct Unreadable: Error {}
    let cleared: EndingRecorder

    func load() throws -> StoredTokens? { throw Unreadable() }
    func save(_ tokens: StoredTokens) throws {}
    func clear() throws { cleared.record(false) }
}

struct SessionEndingTests {
    private func manager(_ store: any TokenStore, _ recorder: EndingRecorder,
                         transport: StubTransport = StubTransport { _ in response(500) }) -> SessionManager {
        SessionManager(
            configuration: testConfiguration,
            transport: transport,
            store: store
        ) { recorder.record((try? store.load()) != nil) }
    }

    private func stored(access: String = makeAccessToken(), refresh: String? = "refresh-1") -> InMemoryTokenStore {
        InMemoryTokenStore(StoredTokens(
            accessToken: access, refreshToken: refresh, expiresAt: AccessTokenClaims(jwt: access)?.expiresAt
        ))
    }

    @Test func aFreshInstallEndsNothing() async {
        let recorder = EndingRecorder()
        let sessions = manager(InMemoryTokenStore(), recorder)
        #expect(await sessions.restore() == nil)
        #expect(recorder.recorded.isEmpty)
    }

    @Test func aUsableStoredSessionEndsNothing() async {
        let recorder = EndingRecorder()
        let sessions = manager(stored(), recorder)
        #expect(await sessions.restore() != nil)
        #expect(recorder.recorded.isEmpty)
    }

    @Test func anExpiredStoredSessionWithoutRefreshEndsBeforeItIsCleared() async throws {
        let recorder = EndingRecorder()
        let store = stored(access: makeAccessToken(exp: Date().addingTimeInterval(-10)), refresh: nil)
        let sessions = manager(store, recorder)
        #expect(await sessions.restore() == nil)
        #expect(recorder.recorded == [true])
        #expect(try store.load() == nil)
    }

    @Test func anUnreadableStoredTokenEnds() async {
        let recorder = EndingRecorder()
        let sessions = manager(stored(access: "not-a-jwt"), recorder)
        #expect(await sessions.restore() == nil)
        #expect(recorder.recorded == [true])
    }

    @Test func anUnreadableStoreEnds() {
        let recorder = EndingRecorder()
        let cleared = EndingRecorder()
        let sessions = SessionManager(
            configuration: testConfiguration,
            transport: StubTransport { _ in response(500) },
            store: UnreadableTokenStore(cleared: cleared)
        ) { recorder.record(false) }
        #expect(sessions.initialSession == nil)
        #expect(recorder.recorded == [false])
        #expect(cleared.recorded.count == 1)
    }

    @Test func aRejectedRefreshEndsBeforeTheTokensAreCleared() async throws {
        let recorder = EndingRecorder()
        let store = stored()
        let transport = StubTransport { request in
            request.url?.path == "/oauth2/token" ? response(400, #"{"error":"invalid_grant"}"#) : response(401)
        }
        let sessions = manager(store, recorder, transport: transport)
        await #expect(throws: APIError.signedOut) {
            try await sessions.send(URLRequest(url: URL(string: "http://localhost:8080/user/me")!))
        }
        #expect(recorder.recorded == [true])
        #expect(try store.load() == nil)
    }

    @Test func signOutEndsBeforeTheTokensAreCleared() async throws {
        let recorder = EndingRecorder()
        let store = stored()
        let sessions = manager(store, recorder, transport: StubTransport { _ in response(204) })
        await sessions.signOut(reason: .passwordChanged)
        #expect(recorder.recorded == [true])
        #expect(try store.load() == nil)
    }
}
