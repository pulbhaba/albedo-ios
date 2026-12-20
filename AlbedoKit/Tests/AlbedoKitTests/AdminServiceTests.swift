@testable import AlbedoKit
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing

/// An admin service signed in as `admin`, answering with `handler`.
func makeAdminService(_ handler: @escaping StubTransport.Handler) -> (AdminService, StubTransport) {
    let transport = StubTransport(handler)
    let store = InMemoryTokenStore(StoredTokens(
        accessToken: makeAccessToken(sub: "admin", roles: ["ROLE_ADMIN"]),
        refreshToken: "refresh",
        expiresAt: Date().addingTimeInterval(3600)
    ))
    let sessions = SessionManager(configuration: testConfiguration, transport: transport, store: store)
    return (AdminService(configuration: testConfiguration, session: sessions), transport)
}

func adminUserJSON(_ username: String, roles: [String] = ["ROLE_USER"], enabled: Bool = true) -> String {
    let list = roles.map { "\"\($0)\"" }.joined(separator: ",")
    return #"{"id":1,"username":"\#(username)","firstName":"Nila","lastName":null,"emailAddress":"n@example.com","#
        + #""displayName":"Night Owl","roles":[\#(list)],"enabled":\#(enabled),"locked":false,"#
        + #""createdTime":"2026-12-20T10:15:30.123456","lastUpdatedTime":null}"#
}

func writerRequestJSON(_ id: Int, username: String = "nila", status: String = "PENDING") -> String {
    #"{"id":\#(id),"username":"\#(username)","firstName":"Nila","lastName":"Perera","#
        + #""requestedRole":"ROLE_EDITOR","evidence":"I write.","status":"\#(status)","resolvedBy":null,"#
        + #""resolvedAt":null,"resolutionReason":null,"createdTime":"2026-12-20T10:15:30"}"#
}

struct AdminServiceTests {
    @Test func listsUsersWithFiltersAndTheToken() async throws {
        let (service, transport) = makeAdminService { _ in
            response(200, #"{"items":[\#(adminUserJSON("nila"))],"total":42,"page":1,"size":20}"#)
        }
        let filters = UserFilters(query: "  a+b@x ", role: .editor, enabled: false)
        let page = try await service.users(filters, page: 1)
        #expect(page.items.map(\.username) == ["nila"])
        #expect(page.items.first?.name == "Night Owl")
        #expect(page.total == 42)
        let request = try #require(transport.requests.first)
        #expect(request.url?.path == "/admin/users")
        #expect(request.url?.query == "query=a%2Bb%40x&role=ROLE_EDITOR&enabled=false&page=1&size=20")
        #expect(request.value(forHTTPHeaderField: "Authorization")?.hasPrefix("Bearer ") == true)
    }

    @Test func aPageWithoutATotalCountsWhatIsKnown() async throws {
        let (service, _) = makeAdminService { _ in response(200, #"{"items":[\#(adminUserJSON("nila"))]}"#) }
        #expect(try await service.users(UserFilters(), page: 2).total == 41)
    }

    @Test(arguments: [(204, ""), (200, #"{"items":[],"total":0}"#)])
    func onlyNoContentOrAnExplicitEmptyPageIsEmpty(status: Int, body: String) async throws {
        let (service, _) = makeAdminService { _ in response(status, body) }
        #expect(try await service.users(UserFilters(), page: 0).items.isEmpty)
    }

    @Test(arguments: ["", "null", "{}", #"{"items":null}"#, "<html></html>", #"{"items":[{"username":"x"}]}"#])
    func anUnreadableUserPageIsAnError(body: String) async throws {
        let (service, _) = makeAdminService { _ in response(200, body) }
        await #expect(throws: APIError.invalidResponse) { try await service.users(UserFilters(), page: 0) }
    }

    @Test func grantsAndRevokesRolesWithTheAnswer() async throws {
        let (service, transport) = makeAdminService { request in
            response(200, adminUserJSON("nila", roles: request.httpMethod == "PUT" ? ["ROLE_EDITOR"] : []))
        }
        let granted = try await service.setRole(.editor, granted: true, for: "nila")
        #expect(granted.has(.editor))
        let revoked = try await service.apply(.role(.editor, granted: false), to: "nila")
        #expect(!revoked.has(.editor))
        #expect(transport.requests.map { "\($0.httpMethod ?? "") \($0.url?.path ?? "")" } == [
            "PUT /admin/users/nila/roles/ROLE_EDITOR", "DELETE /admin/users/nila/roles/ROLE_EDITOR"
        ])
    }

    @Test func sendsEnabledAsAJSONBoolean() async throws {
        let (service, transport) = makeAdminService { _ in response(200, adminUserJSON("nila", enabled: false)) }
        let user = try await service.setEnabled(false, for: "nila")
        #expect(!user.enabled)
        let request = try #require(transport.requests.first)
        #expect(request.httpMethod == "PUT")
        #expect(request.url?.path == "/admin/users/nila/enabled")
        #expect(bodyText(request) == #"{"enabled":false}"#)
    }

    @Test func theLastAdminConflictKeepsTheServiceMessage() async throws {
        let (service, _) = makeAdminService { _ in
            response(409, #"{"message":"The last enabled administrator cannot be disabled.","statusCode":409}"#)
        }
        await #expect(throws: APIError.status(409, message: "The last enabled administrator cannot be disabled.")) {
            try await service.setEnabled(false, for: "admin")
        }
    }

    @Test(arguments: [(200, ""), (204, ""), (200, "null")])
    func aChangeWithoutTheAccountIsNotDone(status: Int, body: String) async throws {
        let (service, _) = makeAdminService { _ in response(status, body) }
        await #expect(throws: APIError.invalidResponse) { try await service.setRole(.admin, granted: true, for: "x") }
    }

    @Test func listsWriterRequestsByStatus() async throws {
        let (service, transport) = makeAdminService { _ in
            response(200, "[\(writerRequestJSON(7)),\(writerRequestJSON(8, status: "APPROVED"))]")
        }
        let requests = try await service.writerRequests(status: .pending)
        #expect(requests.map(\.id) == ["7", "8"])
        #expect(requests.first?.name == "Nila Perera")
        #expect(transport.requests.first?.url?.query == "status=PENDING")
    }

    @Test(arguments: [(204, ""), (200, "[]")])
    func writerRequestsAreEmptyOnlyWhenSaidSo(status: Int, body: String) async throws {
        let (service, _) = makeAdminService { _ in response(status, body) }
        #expect(try await service.writerRequests(status: .pending).isEmpty)
    }

    @Test(arguments: ["", "null", "{}", #"{"items":[]}"#, "[{}]"])
    func anUnreadableRequestListIsAnError(body: String) async throws {
        let (service, _) = makeAdminService { _ in response(200, body) }
        await #expect(throws: APIError.invalidResponse) { try await service.writerRequests(status: .pending) }
    }

    @Test func resolvesWithATrimmedReasonOrNone() async throws {
        let (service, transport) = makeAdminService { request in
            response(200, writerRequestJSON(7, status: request.url?.path.hasSuffix("approve") == true
                ? "APPROVED" : "REJECTED"))
        }
        let approved = try await service.resolve(requestId: "7", approve: true, reason: "  Welcome  ")
        #expect(approved.status == .approved)
        _ = try await service.resolve(requestId: "7", approve: false, reason: "   ")
        let paths = transport.requests.map { $0.url?.path ?? "" }
        #expect(paths == ["/admin/promotions/7/approve", "/admin/promotions/7/reject"])
        #expect(bodyText(transport.requests[0]) == #"{"reason":"Welcome"}"#)
        #expect(bodyText(transport.requests[1]) == "{}")
    }
}
