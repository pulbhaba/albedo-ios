@testable import AlbedoKit
import Foundation
import Testing

struct AccessTokenClaimsTests {
    @Test func readsSubjectRolesNameAndExpiry() throws {
        let token = makeJWT([
            "sub": "ana", "name": "Ana Writes", "roles": ["ROLE_USER", "ROLE_EDITOR"], "exp": 1_800_000_000
        ])
        let claims = try #require(AccessTokenClaims(jwt: token))
        #expect(claims.subject == "ana")
        #expect(claims.name == "Ana Writes")
        #expect(claims.roles == ["ROLE_USER", "ROLE_EDITOR"])
        #expect(claims.expiresAt == Date(timeIntervalSince1970: 1_800_000_000))
    }

    @Test(arguments: ["ROLE_USER ROLE_ADMIN", "ROLE_USER,ROLE_ADMIN", "ROLE_USER, ROLE_ADMIN read"])
    func readsRolesFromAString(raw: String) throws {
        let claims = try #require(AccessTokenClaims(jwt: makeJWT(["sub": "a", "roles": raw])))
        #expect(claims.roles == ["ROLE_USER", "ROLE_ADMIN"])
    }

    @Test func fallsBackToAuthorities() throws {
        let claims = try #require(AccessTokenClaims(jwt: makeJWT(["sub": "a", "authorities": ["ROLE_ADMIN"]])))
        #expect(claims.roles == ["ROLE_ADMIN"])
    }

    @Test func rejectsSomethingThatIsNotAJWT() {
        #expect(AccessTokenClaims(jwt: "opaque-token") == nil)
        #expect(AccessTokenClaims(jwt: "a.%%%.c") == nil)
    }

    @Test func sessionUsesThePenNameElseTheUsername() throws {
        let named = try #require(Session(accessToken: makeAccessToken(sub: "ana", name: "  Ana  ")))
        #expect(named.displayName == "Ana")
        let unnamed = try #require(Session(accessToken: makeAccessToken(sub: "ana", name: " ")))
        #expect(unnamed.displayName == "ana")
        let missing = try #require(Session(accessToken: makeAccessToken(sub: "ana")))
        #expect(missing.displayName == "ana")
    }

    @Test func sessionKeepsKnownRolesOnly() throws {
        let session = try #require(Session(accessToken: makeAccessToken(roles: ["ROLE_EDITOR", "ROLE_SOMETHING"])))
        #expect(session.roles == [.editor])
        #expect(Session(accessToken: makeJWT(["roles": ["ROLE_USER"]])) == nil)
    }

    @Test func expiryComesFromTheTokenElseExpiresIn() {
        let now = Date(timeIntervalSince1970: 1_000)
        let exp = Date(timeIntervalSince1970: 5_000)
        let fromClaim = StoredTokens(
            response: TokenResponse(accessToken: makeAccessToken(exp: exp), refreshToken: "r", expiresIn: 60),
            now: now
        )
        #expect(fromClaim.expiresAt == exp)
        let fromResponse = StoredTokens(
            response: TokenResponse(accessToken: "opaque", refreshToken: nil, expiresIn: 60),
            previousRefreshToken: "old",
            now: now
        )
        #expect(fromResponse.expiresAt == Date(timeIntervalSince1970: 1_060))
        #expect(fromResponse.refreshToken == "old")
    }
}
