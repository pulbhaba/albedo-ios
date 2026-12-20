import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The administration endpoints of the auth service (`ROLE_ADMIN`). Every
/// request goes through the session, so one still on its way after a
/// sign-out is never sent with the next account's token. Bodies are read
/// strictly: a list is empty only for `204` or an explicit empty list, and a
/// change must answer with the changed object, so a broken answer is never
/// an empty list or a change that looks done.
public struct AdminService: Sendable {
    public let baseURL: URL
    let session: SessionManager

    public init(configuration: AppConfiguration, session: SessionManager) {
        baseURL = configuration.authBaseURL
        self.session = session
    }

    // MARK: Users

    /// One page (0-based) of accounts matching `filters`, ordered by username.
    public func users(
        _ filters: UserFilters,
        page: Int,
        size: Int = AdminRules.pageSize
    ) async throws(APIError) -> AdminPage<AdminUser> {
        var query: [URLQueryItem] = []
        if !filters.searchText.isEmpty { query.append(URLQueryItem(name: "query", value: filters.searchText)) }
        if let role = filters.role { query.append(URLQueryItem(name: "role", value: role.rawValue)) }
        if let enabled = filters.enabled { query.append(URLQueryItem(name: "enabled", value: String(enabled))) }
        query.append(URLQueryItem(name: "page", value: String(page)))
        query.append(URLQueryItem(name: "size", value: String(size)))
        let (data, response) = try await send(.json("GET", url(["admin", "users"], query: query)))
        let body = try ResponseReading.page(data, status: response.statusCode, of: AdminUser.self)
        return AdminPage(items: body.items, total: body.total ?? page * size + body.items.count)
    }

    public func user(_ username: String) async throws(APIError) -> AdminUser {
        try await object(.json("GET", url(["admin", "users", username])))
    }

    /// Grants or revokes `role`; answers the account as the service now has it.
    public func setRole(_ role: Role, granted: Bool, for username: String) async throws(APIError) -> AdminUser {
        try await object(.json(granted ? "PUT" : "DELETE", url(["admin", "users", username, "roles", role.rawValue])))
    }

    /// Enables or disables the account (`{"enabled": true|false}`, a JSON boolean).
    public func setEnabled(_ enabled: Bool, for username: String) async throws(APIError) -> AdminUser {
        try await object(jsonRequest("PUT", url(["admin", "users", username, "enabled"]), body: ["enabled": enabled]))
    }

    /// Applies one change from the account screen.
    public func apply(_ change: UserChange, to username: String) async throws(APIError) -> AdminUser {
        switch change {
        case .role(let role, let granted): try await setRole(role, granted: granted, for: username)
        case .enabled(let enabled): try await setEnabled(enabled, for: username)
        }
    }

    // MARK: Writer requests

    /// Writer requests with `status`, as the service orders them.
    public func writerRequests(status: RoleRequest.Status) async throws(APIError) -> [WriterRequest] {
        let query = [URLQueryItem(name: "status", value: status.rawValue)]
        let (data, response) = try await send(.json("GET", url(["admin", "promotions"], query: query)))
        return try ResponseReading.array(data, status: response.statusCode, of: WriterRequest.self)
    }

    /// Approves or rejects a request; a blank reason is left out. Answers the resolved request.
    public func resolve(
        requestId: String,
        approve: Bool,
        reason: String?
    ) async throws(APIError) -> WriterRequest {
        var body: [String: String] = [:]
        if let reason = reason.map(AdminRules.trimmed), !reason.isEmpty { body["reason"] = reason }
        let path = ["admin", "promotions", requestId, approve ? "approve" : "reject"]
        return try await object(jsonRequest("POST", url(path), body: body))
    }

    // MARK: Plumbing

    func url(_ segments: [String], query: [URLQueryItem] = []) -> URL {
        let path = segments.map { "/" + FormEncoding.encode($0) }.joined()
        let base = baseURL.appending(apiPath: path)
        guard !query.isEmpty, var components = URLComponents(url: base, resolvingAgainstBaseURL: false) else {
            return base
        }
        components.percentEncodedQuery = FormEncoding.encode(query.map { ($0.name, $0.value ?? "") })
        return components.url ?? base
    }

    func jsonRequest(_ method: String, _ url: URL, body: some Encodable) -> URLRequest {
        var request = URLRequest.json(method, url)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        request.httpBody = (try? encoder.encode(body)) ?? Data("{}".utf8)
        return request
    }

    func send(_ request: URLRequest) async throws(APIError) -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.send(request)
        guard (200..<300).contains(response.statusCode) else {
            throw .from(status: response.statusCode, data: data)
        }
        return (data, response)
    }

    func object<Value: Decodable>(_ request: URLRequest) async throws(APIError) -> Value {
        let (data, response) = try await send(request)
        return try ResponseReading.object(data, status: response.statusCode, as: Value.self)
    }
}
