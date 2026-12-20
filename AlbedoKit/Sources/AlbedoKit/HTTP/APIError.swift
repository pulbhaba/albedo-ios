import Foundation

/// A failed call to the auth or novels service.
public enum APIError: Error, Equatable, Sendable {
    /// The request did not get an HTTP response (offline, DNS, refused connection).
    case unreachable
    /// The service answered with a non-success status. `message` is the
    /// service's own text, empty when it sent none.
    case status(Int, message: String)
    /// The service answered with a body the app could not read.
    case invalidResponse
    /// There is no signed-in session (or it just ended).
    case signedOut

    public var statusCode: Int? {
        if case .status(let code, _) = self { return code }
        return nil
    }

    public var serverMessage: String {
        if case .status(_, let message) = self { return message }
        return ""
    }

    /// Reads the message from an error body. The auth service sends
    /// `{"message", "statusCode", "data": {"error"}}`, its rate limiter
    /// `{"error"}`, the novels service `{"error", "message"}`; some
    /// endpoints send plain text.
    static func message(from data: Data) -> String {
        guard !data.isEmpty else { return "" }
        if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let message = object["message"] as? String, !trimmed(message).isEmpty {
                return trimmed(message)
            }
            if let nested = object["data"] as? [String: Any], let error = nested["error"] as? String {
                return trimmed(error)
            }
            if let description = object["error_description"] as? String {
                return trimmed(description)
            }
            if let error = object["error"] as? String {
                return trimmed(error)
            }
            return ""
        }
        let text = String(bytes: data, encoding: .utf8) ?? ""
        // An HTML error page is not a message to show.
        return text.contains("<") ? "" : trimmed(text)
    }

    static func from(status: Int, data: Data) -> APIError {
        .status(status, message: message(from: data))
    }

    private static func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
