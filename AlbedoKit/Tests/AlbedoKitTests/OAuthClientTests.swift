@testable import AlbedoKit
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing

struct OAuthClientTests {
    private let pkce = PKCE(verifier: "dBjftJeZ4CVP-mJ92K9qkjeCvPLsk4wANgBUFwoGRHk")

    private var request: AuthorizationRequest {
        AuthorizationRequest(configuration: testConfiguration, pkce: pkce, state: "state-1")
    }

    @Test func buildsTheAuthorizeURL() throws {
        let url = request.url
        #expect(url.absoluteString.hasPrefix("http://localhost:8080/oauth2/authorize?"))
        let items = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        let query = Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
        #expect(query == [
            "response_type": "code",
            "client_id": "albedo-mobile",
            "redirect_uri": "org.akbo.albedo.novels:/oauth2redirect",
            "scope": "read write",
            "code_challenge": "Achka2scG8YcbBh3RlB6xXw3-pFCXl4Gzra9iWo_FHI",
            "code_challenge_method": "S256",
            "state": "state-1"
        ])
        #expect(url.absoluteString.contains("scope=read%20write"))
        #expect(url.absoluteString.contains("redirect_uri=org.akbo.albedo.novels%3A%2Foauth2redirect"))
    }

    @Test func asksForTheLoginFormWhenForced() throws {
        let forced = AuthorizationRequest(
            configuration: testConfiguration, pkce: pkce, state: "state-1", forceLogin: true
        )
        let items = try #require(URLComponents(url: forced.url, resolvingAgainstBaseURL: false)?.queryItems)
        #expect(items.filter { $0.name == "prompt" }.map(\.value) == ["login"])
        #expect(forced.forcesLogin)
        // Everything else is the same request.
        let plain = try #require(URLComponents(url: request.url, resolvingAgainstBaseURL: false)?.queryItems)
        #expect(items.filter { $0.name != "prompt" } == plain)
        #expect(!plain.contains { $0.name == "prompt" })
        #expect(!request.forcesLogin)
        #expect(AuthorizationRequest.make(configuration: testConfiguration, forceLogin: true).url.query?
            .hasSuffix("&prompt=login") == true)
        #expect(AuthorizationRequest.make(configuration: testConfiguration).url.query?.contains("prompt") == false)
    }

    @Test func neverAsksForOpenIDOrSendsASecret() {
        let requests = OAuthRequests(configuration: testConfiguration)
        let all = [
            request.url.absoluteString,
            bodyText(requests.codeExchange(code: "c", request: request)),
            bodyText(requests.refresh(refreshToken: "r"))
        ].joined(separator: " ")
        #expect(!all.contains("openid"))
        #expect(!all.contains("client_secret"))
        #expect(!all.contains("password"))
        #expect(oauthScope == "read write")
    }

    @Test func makesAFreshStateAndVerifierEachTime() {
        let first = AuthorizationRequest.make(configuration: testConfiguration)
        let second = AuthorizationRequest.make(configuration: testConfiguration)
        #expect(first.state != second.state)
        #expect(first.pkce != second.pkce)
    }

    @Test func readsTheCodeFromTheRedirect() throws {
        let callback = URL(string: "org.akbo.albedo.novels:/oauth2redirect?code=abc&state=state-1")!
        #expect(try request.code(from: callback) == "abc")
    }

    @Test func rejectsAnotherState() {
        let callback = URL(string: "org.akbo.albedo.novels:/oauth2redirect?code=abc&state=other")!
        #expect(throws: SignInError.stateMismatch) { try request.code(from: callback) }
        let missing = URL(string: "org.akbo.albedo.novels:/oauth2redirect?code=abc")!
        #expect(throws: SignInError.stateMismatch) { try request.code(from: missing) }
    }

    @Test func acceptsBothFormsOfTheRedirectOnly() throws {
        let doubleSlash = URL(string: "org.akbo.albedo.novels://oauth2redirect/?code=abc&state=state-1")!
        #expect(try request.code(from: doubleSlash) == "abc")
        for other in ["x.y:/cb?code=abc&state=state-1",
                      "org.akbo.albedo.novels:/other?code=abc&state=state-1",
                      "https://evil.example/oauth2redirect?code=abc&state=state-1"] {
            #expect(throws: SignInError.unexpectedRedirect) { try request.code(from: URL(string: other)!) }
        }
    }

    @Test func reportsAnOAuthError() {
        let callback = URL(string:
            "org.akbo.albedo.novels:/oauth2redirect?error=invalid_scope&error_description=Bad%20scope&state=state-1")!
        #expect(throws: SignInError.authorizationFailed("Bad scope")) { try request.code(from: callback) }
        let noCode = URL(string: "org.akbo.albedo.novels:/oauth2redirect?state=state-1")!
        #expect(throws: SignInError.missingCode) { try request.code(from: noCode) }
    }

    @Test func exchangesTheCodeWithTheVerifier() {
        let exchange = OAuthRequests(configuration: testConfiguration).codeExchange(code: "abc", request: request)
        #expect(exchange.url?.absoluteString == "http://localhost:8080/oauth2/token")
        #expect(exchange.httpMethod == "POST")
        #expect(exchange.value(forHTTPHeaderField: "Content-Type") == "application/x-www-form-urlencoded")
        #expect(exchange.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(formFields(exchange) == [
            "grant_type": "authorization_code",
            "code": "abc",
            "redirect_uri": "org.akbo.albedo.novels:/oauth2redirect",
            "client_id": "albedo-mobile",
            "code_verifier": "dBjftJeZ4CVP-mJ92K9qkjeCvPLsk4wANgBUFwoGRHk"
        ])
    }

    @Test func buildsRefreshRevokeAndLogout() {
        let requests = OAuthRequests(configuration: testConfiguration)
        #expect(formFields(requests.refresh(refreshToken: "r+1")) == [
            "grant_type": "refresh_token", "refresh_token": "r+1", "client_id": "albedo-mobile"
        ])
        let revoke = requests.revoke(refreshToken: "r1")
        #expect(revoke.url?.path == "/oauth2/revoke")
        #expect(formFields(revoke) == ["token": "r1", "token_type_hint": "refresh_token", "client_id": "albedo-mobile"])
        let logout = requests.logout(accessToken: "a1", refreshToken: "r1")
        #expect(logout.url?.absoluteString == "http://localhost:8080/user/logout")
        #expect(logout.value(forHTTPHeaderField: "Authorization") == "Bearer a1")
        #expect(jsonBody(logout)["refreshToken"] as? String == "r1")
    }

    @Test func storedTokensNeverPrintTheTokens() {
        let tokens = StoredTokens(accessToken: "secret-access", refreshToken: "secret-refresh", expiresAt: nil)
        let response = TokenResponse(accessToken: "secret-access", refreshToken: "secret-refresh", expiresIn: 60)
        let authorization = AuthorizationRequest(
            configuration: testConfiguration, pkce: PKCE(verifier: "secret-verifier"), state: "secret-state"
        )
        let values: [Any] = [tokens, response, authorization, authorization.pkce]
        for value in values {
            for text in [String(describing: value), String(reflecting: value), String(dumping: value)] {
                #expect(!text.contains("secret"))
            }
        }
    }

    @Test func keepsTheBasePathOfTheAuthURL() {
        let configuration = AppConfiguration(
            authBaseURL: URL(string: "https://example.com/auth/")!,
            novelsBaseURL: URL(string: "https://example.com")!,
            oauthClientID: "albedo-mobile",
            oauthRedirectURI: URL(string: "org.akbo.albedo.novels:/oauth2redirect")!
        )
        let url = AuthorizationRequest(configuration: configuration, pkce: pkce, state: "s").url
        #expect(url.absoluteString.hasPrefix("https://example.com/auth/oauth2/authorize?"))
    }
}

private extension String {
    init(dumping value: some Any) {
        var text = ""
        dump(value, to: &text)
        self = text
    }
}
