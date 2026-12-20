#if DEBUG
import AlbedoKit
import Foundation

/// Debug-only offline sessions for screenshots and manual UI checks.
///
/// Launch with `ALBEDO_FIXTURE=reader|editor|admin|writer` (and optionally
/// `ALBEDO_FIXTURE_AREA=<area>` and `ALBEDO_FIXTURE_REQUEST=pending|rejected`)
/// to start signed in with canned responses instead of the network.
/// `ALBEDO_FIXTURE=signed-out` starts signed out. Release builds do not
/// contain this code.
enum Fixtures {
    static func services(environment: [String: String]) -> AppModel.Services? {
        guard let name = environment["ALBEDO_FIXTURE"] else { return nil }
        let roles: [String]
        switch name {
        case "reader": roles = ["ROLE_USER"]
        case "writer": roles = ["ROLE_USER", "ROLE_EDITOR"]
        case "editor": roles = ["ROLE_EDITOR"]
        case "admin": roles = ["ROLE_ADMIN"]
        default: roles = []
        }
        let store = InMemoryTokenStore(roles.isEmpty ? nil : StoredTokens(
            accessToken: accessToken(roles: roles),
            refreshToken: "fixture-refresh",
            expiresAt: Date().addingTimeInterval(3600)
        ))
        let request = environment["ALBEDO_FIXTURE_REQUEST"] ?? ""
        return AppModel.Services(
            transport: FixtureTransport(roles: roles, roleRequest: request),
            store: store,
            initialArea: environment["ALBEDO_FIXTURE_AREA"].flatMap(AppArea.init(rawValue:))
        )
    }

    static func accessToken(roles: [String], expiresIn: TimeInterval = 3600) -> String {
        let payload: [String: Any] = [
            "sub": "ana", "name": "Ana Perera", "roles": roles,
            "exp": Int(Date().addingTimeInterval(expiresIn).timeIntervalSince1970)
        ]
        let data = (try? JSONSerialization.data(withJSONObject: payload)) ?? Data()
        let body = data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return "eyJhbGciOiJub25lIn0.\(body).fixture"
    }
}

private struct FixtureTransport: HTTPTransport {
    let roles: [String]
    let roleRequest: String

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let path = request.url?.path ?? ""
        let (status, body): (Int, String)
        switch (request.httpMethod ?? "GET", path) {
        case ("GET", "/user/me"), ("PATCH", "/user/me"):
            status = 200
            body = account
        case ("GET", "/user/role-requests/me"):
            status = 200
            body = roleRequest.isEmpty ? "[]" : "[\(requestJSON(roleRequest.uppercased()))]"
        case ("POST", "/user/role-requests"):
            status = 200
            body = requestJSON("PENDING")
        case ("POST", "/oauth2/token"):
            status = 200
            body = #"{"access_token":"\#(Fixtures.accessToken(roles: roles))","refresh_token":"r","expires_in":3600}"#
        default:
            status = 204
            body = ""
        }
        let url = request.url ?? URL(fileURLWithPath: "/")
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)
        return (Data(body.utf8), response ?? HTTPURLResponse())
    }

    private var account: String {
        let roleList = roles.map { "\"\($0)\"" }.joined(separator: ",")
        return """
            {"id":1,"username":"ana","firstName":"Ana","lastName":"Perera","emailAddress":"ana@example.com",
            "displayName":"Ana Perera","roles":[\(roleList)],"createdTime":"2026-03-01T09:30:00"}
            """
    }

    private func requestJSON(_ status: String) -> String {
        let reason = status == "REJECTED" ? #""Please add a writing sample.""# : "null"
        return #"{"id":7,"requestedRole":"ROLE_EDITOR","evidence":"x","status":"\#(status)","#
            + #""resolutionReason":\#(reason)}"#
    }
}
#endif
