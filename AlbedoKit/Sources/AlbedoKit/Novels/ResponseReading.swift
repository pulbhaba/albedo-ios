import Foundation

/// Strict reading of novels-service responses: only a response without a
/// body (`204`) or an explicit `{"items": []}` is an empty list. Any other
/// body that is not the expected shape (an empty `200`, a JSON `null`, an
/// object without an `items` array, an HTML error page) is an error, so a
/// screen never claims "nothing here" when it could not read the answer.
enum ResponseReading {
    private struct ItemsBody<Item: Decodable>: Decodable {
        let items: [Item]
    }

    /// A list page; `total` and `offset` are `nil` when the body has no valid ones.
    struct Page<Item> {
        let items: [Item]
        let total: Int?
        let offset: Int?
    }

    /// Whether the response legitimately has no body: `204` only. An empty
    /// `200` body or a JSON `null` from a proxy or gateway gets an error with
    /// retry, not an empty list.
    static func hasNoBody(_ data: Data, status: Int) -> Bool {
        status == 204
    }

    /// The `items` of a `{items, ...}` body, with `total` and `offset` when the body has valid ones.
    static func page<Item: Decodable>(
        _ data: Data,
        status: Int,
        of _: Item.Type
    ) throws(APIError) -> Page<Item> {
        if hasNoBody(data, status: status) { return Page(items: [], total: nil, offset: nil) }
        // The items must decode; the page figures are optional.
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              object["items"] is [Any]
        else { throw .invalidResponse }
        do {
            let body = try JSONDecoder().decode(ItemsBody<Item>.self, from: data)
            let total = (object["total"] as? Int).flatMap { $0 >= 0 ? $0 : nil }
            let offset = (object["offset"] as? Int).flatMap { $0 >= 0 ? $0 : nil }
            return Page(items: body.items, total: total, offset: offset)
        } catch {
            throw .invalidResponse
        }
    }

    /// A bare JSON array body (`[...]`); `204` is an empty list, any other
    /// shape (an empty `200`, `null`, an object) is an error.
    static func array<Item: Decodable>(_ data: Data, status: Int, of _: Item.Type) throws(APIError) -> [Item] {
        if hasNoBody(data, status: status) { return [] }
        guard (try? JSONSerialization.jsonObject(with: data)) is [Any] else { throw .invalidResponse }
        do {
            return try JSONDecoder().decode([Item].self, from: data)
        } catch {
            throw .invalidResponse
        }
    }

    /// A single object the endpoint must answer with.
    static func object<Value: Decodable>(_ data: Data, status: Int, as _: Value.Type) throws(APIError) -> Value {
        guard !hasNoBody(data, status: status) else { throw .invalidResponse }
        do {
            return try JSONDecoder().decode(Value.self, from: data)
        } catch {
            throw .invalidResponse
        }
    }
}

/// Why a reader screen could not show its content.
public enum ContentError: Error, Equatable, Sendable {
    /// `404`: missing, unpublished, hidden, or (for a novel) no published chapters yet.
    case notFound
    /// `403`: the account lacks the role.
    case forbidden
    /// No HTTP response.
    case unreachable
    /// The service answered with something the app could not read.
    case malformed
    /// The session ended.
    case signedOut
    /// Any other failure; `message` is the service's text, empty when it sent none.
    case server(status: Int, message: String)

    public init(_ error: APIError) {
        switch error {
        case .unreachable: self = .unreachable
        case .invalidResponse: self = .malformed
        case .signedOut: self = .signedOut
        case .status(404, _): self = .notFound
        case .status(403, _): self = .forbidden
        case .status(let code, let message): self = .server(status: code, message: message)
        }
    }

    /// Worth offering "Try again" (everything except a missing or forbidden item).
    public var isRetryable: Bool {
        switch self {
        case .notFound, .forbidden, .signedOut: false
        case .unreachable, .malformed, .server: true
        }
    }
}
