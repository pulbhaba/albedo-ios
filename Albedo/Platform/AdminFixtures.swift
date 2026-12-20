#if DEBUG
import AlbedoKit
import Foundation

/// Canned administration answers (`/admin/...`) for the Debug fixtures.
///
/// `ALBEDO_FIXTURE_ADMIN=users|requests|user:<username>|novels|genres|novel:<id>[:<chapter>]`
/// opens Users, Writer requests, an account, Novels, Genres, a novel or one of
/// its chapters (novels and genres come from `ModerationFixtures`);
/// `ALBEDO_FIXTURE_ADMIN_LIST=empty|error` changes the list answers. On an
/// account, `ALBEDO_FIXTURE_USER_CHANGE=disable` asks to disable it and
/// `disable-sent` also confirms (the signed-in `ana` is the last enabled
/// administrator, so that answers `409`). On Writer requests,
/// `ALBEDO_FIXTURE_RESOLVE=reject:<id>` opens the reason sheet.
enum AdminFixtures {
    static func path(_ environment: [String: String]) -> [AdminRoute] {
        switch environment["ALBEDO_FIXTURE_ADMIN"] {
        case "users"?:
            return [.users]
        case "requests"?:
            return [.writerRequests]
        case let value? where value.hasPrefix("user:"):
            return [.users, .user(username: String(value.dropFirst(5)))]
        case "novels"?:
            return [.novels]
        case "genres"?:
            return [.genres]
        case let value? where value.hasPrefix("novel:"):
            let parts = value.split(separator: ":").map(String.init)
            var path: [AdminRoute] = [.novels, .novel(id: parts[1])]
            if parts.count > 2 { path.append(.chapter(novelId: parts[1], chapterId: parts[2])) }
            return path
        default:
            return []
        }
    }

    static func answer(_ request: URLRequest, option: String) -> (Int, String)? {
        let path = request.url?.path ?? ""
        let method = request.httpMethod ?? "GET"
        let parts = path.split(separator: "/").map(String.init)
        guard parts.first == "admin", parts.count >= 2 else { return nil }
        if option == "error" && method == "GET" && parts.count == 2 {
            return (503, #"{"message":"The auth service is unavailable right now."}"#)
        }
        switch parts[1] {
        case "users": return users(method: method, parts: parts, request: request, option: option)
        case "promotions": return promotions(method: method, parts: parts, request: request, option: option)
        default: return nil
        }
    }

    // MARK: Users

    private static func users(method: String, parts: [String], request: URLRequest, option: String) -> (Int, String) {
        if parts.count == 2 {
            let list = option == "empty" ? [] : accounts
            let items = list.map(\.json).joined(separator: ",")
            return (200, #"{"items":[\#(items)],"total":\#(list.count),"page":0,"size":20}"#)
        }
        guard let account = accounts.first(where: { $0.username == parts[2] }) else {
            return (404, #"{"message":"User not found.","statusCode":404}"#)
        }
        switch (method, parts.count) {
        case ("PUT", 5), ("DELETE", 5):
            return role(parts[4], granted: method == "PUT", account: account)
        case ("PUT", 4):
            let body = try? JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Bool]
            return enabled(body?["enabled"] ?? true, account: account)
        default:
            return (200, account.json)
        }
    }

    private static func role(_ role: String, granted: Bool, account: Account) -> (Int, String) {
        if !granted, role == Role.admin.rawValue, account.username == "ana" {
            return lastAdmin("The last enabled administrator cannot lose ROLE_ADMIN.")
        }
        var changed = account
        changed.roles.removeAll { $0 == role }
        if granted { changed.roles.append(role) }
        return (200, changed.json)
    }

    private static func enabled(_ enabled: Bool, account: Account) -> (Int, String) {
        if !enabled, account.username == "ana" {
            return lastAdmin("The last enabled administrator cannot be disabled.")
        }
        var changed = account
        changed.enabled = enabled
        return (200, changed.json)
    }

    private static func lastAdmin(_ message: String) -> (Int, String) {
        (409, #"{"message":"\#(message)","statusCode":409,"data":{"error":"conflict"}}"#)
    }

    private struct Account {
        let username: String
        let first: String?
        let last: String?
        let pen: String?
        var roles: [String]
        var enabled = true
        var locked = false

        var json: String {
            func text(_ value: String?) -> String { value.map { "\"\($0)\"" } ?? "null" }
            let list = Role.allCases.map(\.rawValue).filter(roles.contains).map { "\"\($0)\"" }
            return #"{"id":1,"username":"\#(username)","firstName":\#(text(first)),"lastName":\#(text(last)),"#
                + #""emailAddress":"\#(username)@example.com","displayName":\#(text(pen)),"#
                + #""roles":[\#(list.joined(separator: ","))],"enabled":\#(enabled),"locked":\#(locked),"#
                + #""createdTime":"2026-03-01T09:30:00.123456","lastUpdatedTime":"2026-12-18T16:05:00.5"}"#
        }
    }

    private static let accounts: [Account] = [
        Account(username: "ana", first: "Ana", last: "Perera", pen: "Ana Perera", roles: ["ROLE_ADMIN"]),
        Account(username: "dilini", first: "Dilini", last: "Fernando", pen: nil, roles: ["ROLE_USER", "ROLE_ADMIN"]),
        Account(username: "kasun", first: "Kasun", last: "Silva", pen: "Lake Writer",
                roles: ["ROLE_USER"], enabled: false),
        Account(username: "nila", first: "Nila", last: "Jayasuriya", pen: "Night Owl",
                roles: ["ROLE_USER", "ROLE_EDITOR"]),
        Account(username: "ravi", first: nil, last: nil, pen: nil, roles: ["ROLE_USER"], locked: true),
        Account(username: "sahan", first: "Sahan", last: "Wijesinghe", pen: "S. W.", roles: ["ROLE_EDITOR"]),
        Account(username: "tharu", first: "Tharushi", last: "Bandara", pen: nil, roles: [])
    ]

    // MARK: Writer requests

    private static func promotions(
        method: String,
        parts: [String],
        request: URLRequest,
        option: String
    ) -> (Int, String) {
        if method == "GET" {
            let status = URLComponents(url: request.url ?? URL(fileURLWithPath: "/"), resolvingAgainstBaseURL: false)?
                .queryItems?.first { $0.name == "status" }?.value ?? "PENDING"
            let list = option == "empty" ? [] : writerRequests.filter { $0.status == status }
            return (200, "[\(list.map(\.json).joined(separator: ","))]")
        }
        guard parts.count == 4, var item = writerRequests.first(where: { $0.id == parts[2] }) else {
            return (404, #"{"message":"Role request not found.","statusCode":404}"#)
        }
        item.status = parts[3] == "approve" ? "APPROVED" : "REJECTED"
        item.resolvedBy = "ana"
        item.reason = (try? JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: String])?[
            "reason"
        ]
        return (200, item.json)
    }

    private struct FixtureRequest {
        let id: String
        let username: String
        let first: String
        let last: String
        let evidence: String
        var status: String
        var resolvedBy: String?
        var reason: String?
        let created: String

        var json: String {
            func text(_ value: String?) -> String { value.map { "\"\($0)\"" } ?? "null" }
            let resolvedAt = resolvedBy == nil ? "null" : #""2026-12-19T11:20:00""#
            return #"{"id":\#(id),"username":"\#(username)","firstName":"\#(first)","lastName":"\#(last)","#
                + #""requestedRole":"ROLE_EDITOR","evidence":"\#(evidence)","status":"\#(status)","#
                + #""resolvedBy":\#(text(resolvedBy)),"resolvedAt":\#(resolvedAt),"#
                + #""resolutionReason":\#(text(reason)),"createdTime":"\#(created)"}"#
        }
    }

    private static let writerRequests: [FixtureRequest] = [
        FixtureRequest(id: "12", username: "kavya", first: "Kavya", last: "Ranasinghe",
                       evidence: "I have written a serial for my school magazine for two years.",
                       status: "PENDING", created: "2026-12-20T08:15:00"),
        FixtureRequest(id: "11", username: "ravi", first: "Ravi", last: "Kumar",
                       evidence: "I translate folk tales and would like to publish them chapter by chapter.",
                       status: "PENDING", created: "2026-12-19T17:40:00"),
        FixtureRequest(id: "10", username: "minu", first: "Minuri", last: "Dias",
                       evidence: "Fantasy novels in Sinhala.",
                       status: "PENDING", created: "2026-12-18T10:05:00"),
        FixtureRequest(id: "9", username: "nila", first: "Nila", last: "Jayasuriya",
                       evidence: "My first novel is ready.", status: "APPROVED", resolvedBy: "ana",
                       reason: "Welcome aboard.", created: "2026-12-10T09:00:00"),
        FixtureRequest(id: "8", username: "kasun", first: "Kasun", last: "Silva",
                       evidence: "x", status: "REJECTED", resolvedBy: "dilini",
                       reason: "Please add a writing sample.", created: "2026-12-08T13:30:00")
    ]
}

/// Each fixture action runs once per launch, not on every appearance.
@MainActor var appliedFixtures: Set<String> = []

extension AdminUserModel {
    /// `ALBEDO_FIXTURE_USER_CHANGE`, once the account shows.
    func applyFixture() {
        guard let user = state.user, appliedFixtures.insert("user").inserted,
              let option = ProcessInfo.processInfo.environment["ALBEDO_FIXTURE_USER_CHANGE"]
        else { return }
        if option.hasPrefix("disable") { request(.enabled(!user.enabled)) }
        if option == "disable-sent" { confirm() }
    }
}

extension WriterRequestsModel {
    /// `ALBEDO_FIXTURE_RESOLVE=approve:<id>|reject:<id>`, once the list shows.
    func applyFixture() {
        guard !state.items.isEmpty, appliedFixtures.insert("resolve").inserted,
              let option = ProcessInfo.processInfo.environment["ALBEDO_FIXTURE_RESOLVE"],
              let request = state.items.first(where: { option.hasSuffix(":\($0.id)") })
        else { return }
        startResolution(request, approve: option.hasPrefix("approve"))
        editReason("Please add a short writing sample to your request.")
    }
}
#endif
