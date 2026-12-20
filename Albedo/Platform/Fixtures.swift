#if DEBUG
import AlbedoKit
import Foundation

/// Debug-only offline sessions for screenshots and manual UI checks.
///
/// Launch with `ALBEDO_FIXTURE=reader|editor|admin|writer` (and optionally
/// `ALBEDO_FIXTURE_AREA=<area>` and `ALBEDO_FIXTURE_REQUEST=pending|rejected`)
/// to start signed in with canned responses instead of the network.
/// `ALBEDO_FIXTURE=signed-out` starts signed out. Novels, novel pages and the
/// reader use `NovelFixtures` (`ALBEDO_FIXTURE_CATALOG`, `ALBEDO_FIXTURE_SEARCH`,
/// `ALBEDO_FIXTURE_NOVEL`, `ALBEDO_FIXTURE_CHAPTER`, `ALBEDO_FIXTURE_LIBRARY`, and
/// `ALBEDO_FIXTURE_READER_THEME=dark|light|sepia`). My novels uses
/// `WriterFixtures` (`ALBEDO_FIXTURE_WRITER`, `ALBEDO_FIXTURE_MANUSCRIPT`,
/// `ALBEDO_FIXTURE_SECTION`). Admin uses `AdminFixtures` (`ALBEDO_FIXTURE_ADMIN`,
/// `ALBEDO_FIXTURE_ADMIN_LIST`, `ALBEDO_FIXTURE_USER_CHANGE`,
/// `ALBEDO_FIXTURE_RESOLVE`). Release builds do not contain this code.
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
        let novels = NovelFixtures.Options(
            catalog: environment["ALBEDO_FIXTURE_CATALOG"] ?? "",
            library: environment["ALBEDO_FIXTURE_LIBRARY"] ?? ""
        )
        var path: [NovelsRoute] = []
        if let novel = environment["ALBEDO_FIXTURE_NOVEL"] {
            path.append(.novel(id: novel))
            if let chapter = environment["ALBEDO_FIXTURE_CHAPTER"] {
                path.append(.chapter(novelId: novel, chapterId: chapter))
            }
        }
        // Each fixture launch starts from known reader settings.
        let theme = environment["ALBEDO_FIXTURE_READER_THEME"].flatMap(ReaderSettings.Theme.init(rawValue:)) ?? .dark
        UserDefaults.standard.set(ReaderSettings(theme: theme).encoded(), forKey: ReaderSettings.storageKey)
        return AppModel.Services(
            transport: FixtureTransport(
                roles: roles, roleRequest: request, novels: novels, writer: environment["ALBEDO_FIXTURE_WRITER"] ?? "",
                admin: environment["ALBEDO_FIXTURE_ADMIN_LIST"] ?? ""
            ),
            store: store,
            initialArea: environment["ALBEDO_FIXTURE_AREA"].flatMap(AppArea.init(rawValue:)),
            initialNovelsPath: path,
            initialWriterPath: writerPath(environment),
            initialAdminPath: AdminFixtures.path(environment),
            initialCatalogFilters: CatalogFilters(query: environment["ALBEDO_FIXTURE_SEARCH"] ?? "")
        )
    }

    /// `ALBEDO_FIXTURE_MANUSCRIPT=new` opens New novel, any other value that
    /// novel's page; `ALBEDO_FIXTURE_DRAFT=<chapter>` then opens the editor
    /// (`ALBEDO_FIXTURE_DRAFT_COPY=1` leaves unsaved text on the device first).
    private static func writerPath(_ environment: [String: String]) -> [WriterRoute] {
        switch environment["ALBEDO_FIXTURE_MANUSCRIPT"] {
        case nil:
            return []
        case "new":
            return [.newNovel]
        case let id?:
            guard let chapter = environment["ALBEDO_FIXTURE_DRAFT"] else { return [.novel(id: id)] }
            if environment["ALBEDO_FIXTURE_DRAFT_COPY"] == "1" {
                let key = DraftKey(username: "ana", novelId: id, chapterId: chapter)
                let copy = LocalDraft(
                    title: "A Light Under the Bo Tree",
                    body: "The rain came early that year. Nila kept the lantern lit all night, "
                        + "and wrote down every name it showed her.",
                    baseUpdatedAt: nil,
                    storedAt: Date().addingTimeInterval(-3600)
                )
                FileDraftStore.standard()?.saveCopy(copy, for: key)
            }
            return [.novel(id: id), .chapter(novelId: id, chapterId: chapter)]
        }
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
    let novels: NovelFixtures.Options
    let writer: String
    let admin: String

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let path = request.url?.path ?? ""
        let method = request.httpMethod ?? "GET"
        let (status, body): (Int, String)
        if let answer = AdminFixtures.answer(request, option: admin)
            ?? ModerationFixtures.answer(request, option: admin)
            ?? WriterFixtures.answer(method: method, path: path, option: writer)
            ?? NovelFixtures.answer(method: method, path: path, options: novels) {
            (status, body) = answer
            return Self.response(request, status, body)
        }
        switch (method, path) {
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
        return Self.response(request, status, body)
    }

    private static func response(_ request: URLRequest, _ status: Int, _ body: String) -> (Data, HTTPURLResponse) {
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
