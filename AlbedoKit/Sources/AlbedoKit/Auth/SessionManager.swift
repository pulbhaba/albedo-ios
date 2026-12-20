import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Why a session ended.
public enum SessionEnd: Equatable, Sendable {
    /// The user signed out.
    case signedOut
    /// The session could not be renewed (the refresh token was rejected or is missing).
    case expired
    /// The password changed, which revokes every refresh token.
    case passwordChanged
}

public enum SessionChange: Equatable, Sendable {
    /// Signed in, or the token was refreshed (roles and pen name may have changed).
    case updated(Session)
    case ended(SessionEnd)
}

/// Owns the signed-in session: signs in with a PKCE authorization code,
/// attaches the access token to requests, renews it with the rotating refresh
/// token, and signs out.
///
/// At most one refresh runs at a time; requests that need a new token while
/// it runs wait for it and use its result.
public actor SessionManager {
    /// Refresh this long before the access token expires.
    public static let refreshLeeway: TimeInterval = 30

    /// Every sign-in, refresh and end of the session, for the app state.
    public nonisolated let changes: AsyncStream<SessionChange>
    private let continuation: AsyncStream<SessionChange>.Continuation

    private let requests: OAuthRequests
    private let transport: any HTTPTransport
    private let store: any TokenStore
    private let now: @Sendable () -> Date
    /// Runs whenever a session ends, before its tokens are cleared.
    private let sessionEnding: @Sendable () -> Void

    private var tokens: StoredTokens?
    private var refreshTask: Task<StoredTokens, Error>?
    /// Changes whenever the session starts or ends, so a refresh that finishes
    /// after sign-out cannot bring the old session back.
    private var generation = 0

    public init(
        configuration: AppConfiguration,
        transport: any HTTPTransport,
        store: any TokenStore,
        sessionEnding: @escaping @Sendable () -> Void = {},
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        requests = OAuthRequests(configuration: configuration)
        self.transport = transport
        self.store = store
        self.now = now
        self.sessionEnding = sessionEnding
        (changes, continuation) = AsyncStream.makeStream(of: SessionChange.self)
        let restored = Self.usableTokens(in: store, now: now(), sessionEnding: sessionEnding)
        tokens = restored
        initialSession = restored.flatMap { Session(accessToken: $0.accessToken) }
        initialSessionNeedsRefresh = restored?.isExpired(at: now(), leeway: Self.refreshLeeway) ?? false
    }

    /// The session restored from the token store at launch, if any.
    public nonisolated let initialSession: Session?
    /// True when the restored access token has expired (or is about to), so
    /// the session should be renewed before it is shown as signed in.
    public nonisolated let initialSessionNeedsRefresh: Bool

    /// The session described by the current access token.
    public var session: Session? {
        tokens.flatMap { Session(accessToken: $0.accessToken) }
    }

    /// The session loaded from the token store when the manager was made.
    public func restore() -> Session? {
        session
    }

    /// Stored tokens that still describe a usable session. An unreadable
    /// session, or an expired access token without a refresh token, cannot be
    /// used, so it is discarded: that ends a session, and `sessionEnding` runs
    /// first. An empty store (a fresh install, or signed out) ends nothing.
    private static func usableTokens(
        in store: any TokenStore,
        now: Date,
        sessionEnding: @Sendable () -> Void
    ) -> StoredTokens? {
        let stored: StoredTokens
        do {
            guard let loaded = try store.load() else { return nil }
            stored = loaded
        } catch {
            sessionEnding()
            try? store.clear()
            return nil
        }
        guard Session(accessToken: stored.accessToken) != nil,
              !(stored.refreshToken == nil && stored.isExpired(at: now))
        else {
            sessionEnding()
            try? store.clear()
            return nil
        }
        return stored
    }

    // MARK: Sign-in

    /// Finishes a sign-in: checks the redirect, exchanges the code with the
    /// PKCE verifier and stores the tokens.
    @discardableResult
    public func completeSignIn(_ request: AuthorizationRequest, callback: URL) async throws(SignInError) -> Session {
        let code = try request.code(from: callback)
        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await transport.send(requests.codeExchange(code: code, request: request))
        } catch {
            throw .tokenRequestFailed(.unreachable)
        }
        guard (200..<300).contains(response.statusCode) else {
            throw .tokenRequestFailed(.from(status: response.statusCode, data: data))
        }
        guard let token = try? JSONDecoder().decode(TokenResponse.self, from: data),
              let session = Session(accessToken: token.accessToken)
        else { throw .invalidToken }
        let stored = StoredTokens(response: token, now: now())
        generation += 1
        refreshTask = nil
        tokens = stored
        try? store.save(stored)
        continuation.yield(.updated(session))
        return session
    }

    // MARK: Authorized requests

    /// Sends `request` with the access token. A token about to expire is
    /// refreshed first; a `401` triggers one refresh and one retry.
    public func send(_ request: URLRequest) async throws(APIError) -> (Data, HTTPURLResponse) {
        try await send(request, via: transport)
    }

    /// Sends `request` through another transport (an upload that reports
    /// progress, for example) with the same token handling as `send(_:)`.
    public func send(
        _ request: URLRequest,
        via transport: any HTTPTransport
    ) async throws(APIError) -> (Data, HTTPURLResponse) {
        let startedIn = generation
        var current = try await usableTokens()
        let first = try await perform(request, accessToken: current.accessToken, transport: transport)
        guard first.1.statusCode == 401, !requests.isSessionEndpoint(request.url) else { return first }
        current = try await refreshedTokens(replacing: current.accessToken)
        // Never retry one session's request with another session's token.
        guard generation == startedIn else { throw .signedOut }
        return try await perform(request, accessToken: current.accessToken, transport: transport)
    }

    /// Renews the session now, for example after a pen-name change or an
    /// approved writer request, and returns the updated session.
    @discardableResult
    public func refresh() async throws(APIError) -> Session {
        let renewed = try await refreshedTokens(replacing: nil)
        guard let session = Session(accessToken: renewed.accessToken) else { throw .invalidResponse }
        return session
    }

    private func usableTokens() async throws(APIError) -> StoredTokens {
        guard let tokens else { throw .signedOut }
        if tokens.refreshToken != nil, tokens.isExpired(at: now(), leeway: Self.refreshLeeway) {
            return try await refreshedTokens(replacing: tokens.accessToken)
        }
        return tokens
    }

    private func perform(
        _ request: URLRequest,
        accessToken: String,
        transport: any HTTPTransport
    ) async throws(APIError) -> (Data, HTTPURLResponse) {
        var authorized = request
        authorized.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        do {
            return try await transport.send(authorized)
        } catch {
            throw .unreachable
        }
    }

    /// New tokens from the refresh grant, shared by every caller while one
    /// request is in flight.
    ///
    /// - Parameter sent: The access token a failed request used. When the
    ///   session already holds a different one, another request has refreshed
    ///   it, and that token is returned without a new refresh.
    private func refreshedTokens(replacing sent: String?) async throws(APIError) -> StoredTokens {
        if let refreshTask {
            let joinedIn = generation
            let renewed = try await Self.result(of: refreshTask)
            // The session ended (and maybe another began) while waiting.
            guard generation == joinedIn else { throw .signedOut }
            return renewed
        }
        guard let current = tokens else { throw .signedOut }
        if let sent, sent != current.accessToken {
            return current
        }
        guard let refreshToken = current.refreshToken else {
            end(.expired)
            throw .signedOut
        }

        let request = requests.refresh(refreshToken: refreshToken)
        let transport = transport
        let now = now
        let task = Task { () throws -> StoredTokens in
            try await Self.performRefresh(request, refreshToken: refreshToken, transport: transport, now: now)
        }
        refreshTask = task
        let startedIn = generation
        defer {
            // A sign-out may have detached this task and a new session started its own.
            if refreshTask == task { refreshTask = nil }
        }

        do throws(APIError) {
            let renewed = try await Self.result(of: task)
            guard generation == startedIn else {
                // The session ended while the refresh ran: the server already
                // rotated the refresh token, so revoke the new one and drop it.
                await revokeDiscarded(renewed)
                throw APIError.signedOut
            }
            tokens = renewed
            try? store.save(renewed)
            if let session = Session(accessToken: renewed.accessToken) {
                continuation.yield(.updated(session))
            }
            return renewed
        } catch {
            // A rejected refresh token cannot be used again: the session is over.
            // A network failure leaves the session for a later attempt.
            if error.isRejectedRefresh, generation == startedIn {
                end(.expired)
            }
            throw error.isRejectedRefresh ? .signedOut : error
        }
    }

    private static func performRefresh(
        _ request: URLRequest,
        refreshToken: String,
        transport: any HTTPTransport,
        now: @Sendable () -> Date
    ) async throws(APIError) -> StoredTokens {
        let (data, response): (Data, HTTPURLResponse)
        do {
            (data, response) = try await transport.send(request)
        } catch {
            throw .unreachable
        }
        guard (200..<300).contains(response.statusCode) else {
            throw .from(status: response.statusCode, data: data)
        }
        guard let token = try? JSONDecoder().decode(TokenResponse.self, from: data),
              Session(accessToken: token.accessToken) != nil
        else { throw .invalidResponse }
        return StoredTokens(response: token, previousRefreshToken: refreshToken, now: now())
    }

    private static func result(of task: Task<StoredTokens, Error>) async throws(APIError) -> StoredTokens {
        do {
            return try await task.value
        } catch let error as APIError {
            throw error.isRejectedRefresh ? .signedOut : error
        } catch {
            throw .unreachable
        }
    }

    private func revokeDiscarded(_ tokens: StoredTokens) async {
        guard let refreshToken = tokens.refreshToken else { return }
        var request = requests.revoke(refreshToken: refreshToken)
        request.timeoutInterval = 10
        _ = try? await transport.send(request)
    }

    // MARK: Sign-out

    /// Revokes the tokens on the server, then clears the session.
    ///
    /// `POST /user/logout` revokes both tokens while the access token is
    /// valid; otherwise, or when it fails, the refresh token is revoked at
    /// `POST /oauth2/revoke`. The local session ends either way.
    public func signOut(reason: SessionEnd = .signedOut) async {
        guard let current = tokens else {
            end(reason)
            return
        }
        end(reason)

        var loggedOut = false
        if !current.isExpired(at: now()) {
            var request = requests.logout(accessToken: current.accessToken, refreshToken: current.refreshToken)
            request.timeoutInterval = 10
            if let (_, response) = try? await transport.send(request) {
                loggedOut = (200..<300).contains(response.statusCode)
            }
        }
        if !loggedOut, let refreshToken = current.refreshToken {
            var request = requests.revoke(refreshToken: refreshToken)
            request.timeoutInterval = 10
            _ = try? await transport.send(request)
        }
    }

    /// Clears the session locally and reports why. `sessionEnding` runs
    /// before the tokens are cleared, so its effect (the app's sign-in prompt
    /// flag) is in place even if the app stops right after.
    private func end(_ reason: SessionEnd) {
        sessionEnding()
        generation += 1
        // Detach, but do not cancel, a refresh in flight: if the server has
        // rotated the refresh token, its owner revokes the new one.
        refreshTask = nil
        tokens = nil
        try? store.clear()
        continuation.yield(.ended(reason))
    }
}

extension APIError {
    /// The token endpoint refused the refresh token (`400 invalid_grant`, or `401`).
    var isRejectedRefresh: Bool {
        if case .signedOut = self { return true }
        guard let code = statusCode else { return false }
        return code == 400 || code == 401
    }
}
