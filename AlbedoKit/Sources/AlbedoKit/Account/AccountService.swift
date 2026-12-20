import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The outcome of a password reset request. The confirmation is the same
/// whether or not the account exists.
public enum PasswordResetResult: Equatable, Sendable {
    case requested
    case rateLimited
    case unreachable
}

/// Account self-service and the public sign-up and reset endpoints of the
/// auth service.
public struct AccountService: Sendable {
    private let baseURL: URL
    private let session: SessionManager
    private let transport: any HTTPTransport

    public init(configuration: AppConfiguration, session: SessionManager, transport: any HTTPTransport) {
        baseURL = configuration.authBaseURL
        self.session = session
        self.transport = transport
    }

    private func url(_ path: String) -> URL {
        baseURL.appending(apiPath: path)
    }

    // MARK: Signed in

    public func myAccount() async throws(APIError) -> MyAccount {
        try await authorized(.json("GET", url("/user/me")))
    }

    /// Saves the changed profile fields.
    public func update(_ update: ProfileUpdate) async throws(APIError) -> MyAccount {
        try await authorized(Self.encoded("PATCH", url("/user/me"), update))
    }

    /// Replaces the password. The service then revokes every refresh token of
    /// the account, so the caller signs out.
    public func changePassword(current: String, new: String) async throws(APIError) {
        struct Body: Encodable {
            let currentPassword: String
            let newPassword: String
        }
        let body = Body(currentPassword: current, newPassword: new)
        try await authorizedWithoutBody(Self.encoded("PUT", url("/user/me/password"), body))
    }

    /// The account's role requests, newest first.
    public func myRoleRequests() async throws(APIError) -> [RoleRequest] {
        try await authorized(.json("GET", url("/user/role-requests/me")))
    }

    public func requestWriterRole(evidence: String) async throws(APIError) -> RoleRequest {
        struct Body: Encodable {
            let requestedRole: String
            let evidence: String
        }
        let body = Body(requestedRole: Role.editor.rawValue, evidence: evidence)
        return try await authorized(Self.encoded("POST", url("/user/role-requests"), body))
    }

    // MARK: Public

    /// Creates a reader account (`ROLE_USER`).
    public func register(_ registration: Registration) async throws(APIError) {
        let request = try Self.encoded("POST", url("/public/user/register"), registration)
        let (data, response) = try await send(request)
        guard (200..<300).contains(response.statusCode) else {
            throw .from(status: response.statusCode, data: data)
        }
    }

    /// Asks the service to email a reset link. Any answer except the rate
    /// limit counts as requested, so the result never reveals whether the
    /// account exists.
    public func requestPasswordReset(username: String) async -> PasswordResetResult {
        let name = AccountRules.trimmed(username)
        // Only a well-formed username can name an account; anything else gets
        // the same neutral answer without a request (and never a `..` path).
        guard AccountRules.isValidUsernameFormat(name) else { return .requested }
        let request = URLRequest.json("GET", url("/public/user/\(FormEncoding.encode(name))/reset-password"))
        do {
            let (_, response) = try await send(request)
            return response.statusCode == 429 ? .rateLimited : .requested
        } catch {
            return .unreachable
        }
    }

    // MARK: Plumbing

    private static func encoded(_ method: String, _ url: URL, _ body: some Encodable) throws(APIError) -> URLRequest {
        do {
            return try URLRequest.json(method, url, body: body)
        } catch {
            throw .invalidResponse
        }
    }

    private func send(_ request: URLRequest) async throws(APIError) -> (Data, HTTPURLResponse) {
        do {
            return try await transport.send(request)
        } catch {
            throw .unreachable
        }
    }

    private func authorized<Response: Decodable>(_ request: URLRequest) async throws(APIError) -> Response {
        let (data, response) = try await session.send(request)
        guard (200..<300).contains(response.statusCode) else {
            throw .from(status: response.statusCode, data: data)
        }
        do {
            return try JSONDecoder().decode(Response.self, from: data)
        } catch {
            throw .invalidResponse
        }
    }

    private func authorizedWithoutBody(_ request: URLRequest) async throws(APIError) {
        let (data, response) = try await session.send(request)
        guard (200..<300).contains(response.statusCode) else {
            throw .from(status: response.statusCode, data: data)
        }
    }
}
