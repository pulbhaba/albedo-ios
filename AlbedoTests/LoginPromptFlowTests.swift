@testable import Albedo
import AlbedoKit
import Foundation
import Testing

/// Answers the token endpoint with `status` (a fresh reader session on `200`)
/// and everything else with `204`.
private struct TokenTransport: HTTPTransport {
    let status: Int

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let url = request.url ?? URL(fileURLWithPath: "/")
        let isToken = url.path == "/oauth2/token"
        let code = isToken ? status : 204
        let access = Fixtures.accessToken(roles: ["ROLE_USER"])
        let body = isToken && status == 200
            ? #"{"access_token":"\#(access)","refresh_token":"r","expires_in":3600}"#
            : #"{"error":"invalid_grant"}"#
        let response = HTTPURLResponse(url: url, statusCode: code, httpVersion: "HTTP/1.1", headerFields: nil)
        return (Data(body.utf8), response ?? HTTPURLResponse())
    }
}

/// The hosted sign-in page: answers with a code for the request's `state`,
/// or as if the user closed it.
@MainActor
private final class FakeAuthenticator: WebAuthenticator {
    let cancel: Bool
    private(set) var urls: [URL] = []

    init(cancel: Bool = false) {
        self.cancel = cancel
    }

    func authenticate(url: URL, callbackScheme: String) async throws -> URL {
        urls.append(url)
        if cancel { throw CancellationError() }
        let state = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
            .first { $0.name == "state" }?.value ?? ""
        return URL(string: "\(callbackScheme):/oauth2redirect?code=abc&state=\(state)")!
    }

    var lastPrompt: String? {
        urls.last.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems }?
            .first { $0.name == "prompt" }?.value
    }
}

@MainActor
struct LoginPromptFlowTests {
    private let info = Bundle.main.infoDictionary ?? [:]

    private func services(
        store: InMemoryTokenStore = InMemoryTokenStore(),
        tokenStatus: Int = 200
    ) throws -> AppModel.Services {
        let suite = "org.akbo.albedo.tests.\(UUID().uuidString)"
        var services = AppModel.Services(transport: TokenTransport(status: tokenStatus), store: store)
        services.defaults = try #require(UserDefaults(suiteName: suite))
        return services
    }

    private func waitUntilSignedOut(_ model: AppModel) async {
        for _ in 0..<100 where model.state != .signedOut {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    @Test func aFreshInstallDoesNotForceTheLoginForm() throws {
        let model = AppModel(infoDictionary: info, services: try services())
        #expect(model.state == .signedOut)
        #expect(!model.loginPrompt.isRequired)
    }

    @Test func anUnusableStoredSessionForcesTheLoginForm() throws {
        let store = InMemoryTokenStore(StoredTokens(accessToken: "not-a-jwt", refreshToken: nil, expiresAt: nil))
        let model = AppModel(infoDictionary: info, services: try services(store: store))
        #expect(model.state == .signedOut)
        #expect(model.loginPrompt.isRequired)
    }

    @Test func aRejectedRefreshAtLaunchForcesTheLoginForm() async throws {
        let expired = StoredTokens(
            accessToken: Fixtures.accessToken(roles: ["ROLE_USER"], expiresIn: -60),
            refreshToken: "revoked",
            expiresAt: Date().addingTimeInterval(-60)
        )
        let model = AppModel(infoDictionary: info, services: try services(store: InMemoryTokenStore(expired),
                                                                           tokenStatus: 400))
        await waitUntilSignedOut(model)
        #expect(model.notice == .sessionExpired)
        #expect(model.loginPrompt.isRequired)
    }

    @Test func aPasswordChangeForcesTheLoginForm() async throws {
        let tokens = StoredTokens(accessToken: Fixtures.accessToken(roles: ["ROLE_USER"]), refreshToken: "r",
                                  expiresAt: nil)
        let model = AppModel(infoDictionary: info, services: try services(store: InMemoryTokenStore(tokens)))
        #expect(!model.loginPrompt.isRequired)
        await model.signOut(reason: .passwordChanged)
        await waitUntilSignedOut(model)
        #expect(model.loginPrompt.isRequired)
    }

    @Test func aCancelledOrFailedSignInKeepsAskingAndASuccessfulOneStops() async throws {
        let services = try self.services()
        let model = AppModel(infoDictionary: info, services: services)
        model.loginPrompt.require()

        let closed = FakeAuthenticator(cancel: true)
        await model.signIn(using: closed)
        #expect(closed.lastPrompt == "login")
        #expect(model.loginPrompt.isRequired)

        var failing = services
        failing.transport = TokenTransport(status: 400)
        let failedModel = AppModel(infoDictionary: info, services: failing)
        let rejected = FakeAuthenticator()
        await failedModel.signIn(using: rejected)
        #expect(rejected.lastPrompt == "login")
        #expect(failedModel.signInError == .failed)
        #expect(failedModel.loginPrompt.isRequired)

        let accepted = FakeAuthenticator()
        await model.signIn(using: accepted)
        #expect(accepted.lastPrompt == "login")
        #expect(model.session?.username == "ana")
        #expect(!model.loginPrompt.isRequired)

        // The next sign-in (after this session) no longer forces the form until a session ends.
        let next = AppModel(infoDictionary: info, services: try self.services())
        let plain = FakeAuthenticator(cancel: true)
        await next.signIn(using: plain)
        #expect(plain.lastPrompt == nil)
    }
}
