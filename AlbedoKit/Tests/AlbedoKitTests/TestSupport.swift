@testable import AlbedoKit
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

let testConfiguration = AppConfiguration(
    authBaseURL: URL(string: "http://localhost:8080")!,
    novelsBaseURL: URL(string: "http://localhost:8000")!,
    oauthClientID: "albedo-mobile",
    oauthRedirectURI: URL(string: "org.akbo.albedo.novels:/oauth2redirect")!
)

/// An unsigned JWT with the given payload.
func makeJWT(_ payload: [String: Any]) -> String {
    let header = Base64URL.encode(Array(#"{"alg":"none"}"#.utf8))
    let body = Base64URL.encode(Array((try? JSONSerialization.data(withJSONObject: payload)) ?? Data()))
    return "\(header).\(body).signature"
}

func makeAccessToken(
    sub: String = "reader",
    name: String? = nil,
    roles: [String] = ["ROLE_USER"],
    exp: Date = Date().addingTimeInterval(3600),
    marker: String = ""
) -> String {
    var payload: [String: Any] = ["sub": sub, "roles": roles, "exp": Int(exp.timeIntervalSince1970), "jti": marker]
    payload["name"] = name
    return makeJWT(payload)
}

func formFields(_ request: URLRequest) -> [String: String] {
    let body = bodyText(request)
    var fields: [String: String] = [:]
    for pair in body.split(separator: "&") {
        let parts = pair.split(separator: "=", maxSplits: 1).map(String.init)
        fields[parts[0].removingPercentEncoding!] = parts.count > 1 ? parts[1].removingPercentEncoding! : ""
    }
    return fields
}

func jsonBody(_ request: URLRequest) -> [String: Any] {
    (try? JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any]) ?? [:]
}

func bodyText(_ request: URLRequest) -> String {
    String(bytes: request.httpBody ?? Data(), encoding: .utf8) ?? ""
}

func response(_ status: Int, _ json: String = "") -> (Data, HTTPURLResponse) {
    let url = URL(string: "http://localhost")!
    return (Data(json.utf8), HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!)
}

func tokenJSON(access: String, refresh: String?, expiresIn: Int = 3600) -> String {
    var object: [String: Any] = ["access_token": access, "token_type": "Bearer", "expires_in": expiresIn]
    object["refresh_token"] = refresh
    let data = (try? JSONSerialization.data(withJSONObject: object)) ?? Data()
    return String(bytes: data, encoding: .utf8) ?? ""
}

/// A transport that answers with `handler` and records every request.
final class StubTransport: HTTPTransport, @unchecked Sendable {
    typealias Handler = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

    private let lock = NSLock()
    private var recorded: [URLRequest] = []
    private let handler: Handler

    init(_ handler: @escaping Handler) {
        self.handler = handler
    }

    var requests: [URLRequest] {
        lock.withLock { recorded }
    }

    func requests(to path: String) -> [URLRequest] {
        requests.filter { $0.url?.path == path }
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        lock.withLock { recorded.append(request) }
        return try await handler(request)
    }
}
