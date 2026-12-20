import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Sends one HTTP request. `URLSessionTransport` is the real one; tests and
/// Debug fixtures substitute their own.
public protocol HTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

public struct URLSessionTransport: HTTPTransport {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }
        return (data, http)
    }
}

/// `application/x-www-form-urlencoded` and query encoding: every character
/// except the RFC 3986 unreserved ones is percent-encoded.
enum FormEncoding {
    private static let unreserved = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"
    )

    static func encode(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: unreserved) ?? value
    }

    /// `key=value&...` in the given order.
    static func encode(_ pairs: KeyValuePairs<String, String>) -> String {
        encode(pairs.map { ($0.key, $0.value) })
    }

    static func encode(_ pairs: [(String, String)]) -> String {
        pairs.map { "\(encode($0.0))=\(encode($0.1))" }.joined(separator: "&")
    }
}

extension URLRequest {
    /// A form POST, as the OAuth token and revocation endpoints expect.
    static func formPost(_ url: URL, _ pairs: [(String, String)]) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = Data(FormEncoding.encode(pairs).utf8)
        return request
    }

    /// A request without a body that accepts JSON.
    static func json(_ method: String, _ url: URL) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    /// A request with a JSON body.
    static func json<Body: Encodable>(_ method: String, _ url: URL, body: Body) throws -> URLRequest {
        var request = json(method, url)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(body)
        return request
    }
}

extension URL {
    /// The base URL with `path` appended, keeping any base path.
    func appending(apiPath path: String) -> URL {
        var text = absoluteString
        while text.hasSuffix("/") {
            text.removeLast()
        }
        return URL(string: text + path) ?? self
    }
}
