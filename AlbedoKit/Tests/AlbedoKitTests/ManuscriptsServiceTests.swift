@testable import AlbedoKit
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing

/// A manuscripts service signed in as a writer, answering with `handler`.
func makeManuscriptsService(
    _ handler: @escaping StubTransport.Handler
) -> (ManuscriptsService, StubTransport) {
    let transport = StubTransport(handler)
    let store = InMemoryTokenStore(StoredTokens(
        accessToken: makeAccessToken(sub: "ana", roles: ["ROLE_EDITOR"]),
        refreshToken: "refresh",
        expiresAt: Date().addingTimeInterval(3600)
    ))
    let sessions = SessionManager(configuration: testConfiguration, transport: transport, store: store)
    return (ManuscriptsService(configuration: testConfiguration, session: sessions), transport)
}

let manuscriptJSON = #"""
{"id":"n1","title":"The River Road","status":"draft","synopsis":null,"coverUrl":"https://example.com/c.jpg",
"coverImageUrl":null,"genres":["fantasy"],"tags":["river"],"completionStatus":"ongoing","isbn":"030640615X",
"publishedChapterCount":0,"chapterCount":2,"draftChapterCount":2,"updatedAt":"2026-12-19T10:00:00+00:00",
"moderation":null}
"""#

func chapterJSON(
    _ id: String,
    order: Int,
    status: String = "draft",
    changes: Bool = false,
    title: String? = nil
) -> String {
    #"{"chapterId":"\#(id)","title":"\#(title ?? "Chapter \(id)")","displayOrder":\#(order),"#
        + #""status":"\#(status)","hasUnpublishedChanges":\#(changes),"wordCount":120,"#
        + #""updatedAt":"2026-12-19T10:00:0\#(order)+00:00","publishedAt":null}"#
}

struct ManuscriptsServiceTests {
    @Test func listsEveryNovelWithTheToken() async throws {
        let (service, transport) = makeManuscriptsService { _ in
            response(200, #"{"items":[\#(manuscriptJSON)],"total":1,"limit":100,"offset":0}"#)
        }
        let novels = try await service.manuscripts()
        #expect(novels.map(\.id) == ["n1"])
        let request = try #require(transport.requests.first)
        #expect(request.url?.absoluteString == "http://localhost:8000/manuscripts?limit=100&offset=0")
        #expect(request.value(forHTTPHeaderField: "Authorization")?.hasPrefix("Bearer ") == true)
    }

    @Test func readsEveryPage() async throws {
        let page = (0..<100).map { #"{"id":"a\#($0)","title":"T"}"# }.joined(separator: ",")
        let (service, transport) = makeManuscriptsService { request in
            request.url?.query?.contains("offset=0") == true
                ? response(200, #"{"items":[\#(page)],"total":101}"#)
                : response(200, #"{"items":[{"id":"last","title":"T"}],"total":101}"#)
        }
        #expect(try await service.manuscripts().count == 101)
        #expect(transport.requests.count == 2)
    }

    @Test func pagesWithoutATotalContinueWhileFull() async throws {
        let full = (0..<100).map { #"{"id":"a\#($0)","title":"T"}"# }.joined(separator: ",")
        let second = (0..<100).map { #"{"id":"b\#($0)","title":"T"}"# }.joined(separator: ",")
        let (service, transport) = makeManuscriptsService { request in
            switch request.url?.query ?? "" {
            case let query where query.contains("offset=0"): response(200, #"{"items":[\#(full)]}"#)
            case let query where query.contains("offset=100"): response(200, #"{"items":[\#(second)]}"#)
            default: response(200, #"{"items":[{"id":"last","title":"T"}]}"#)
            }
        }
        #expect(try await service.manuscripts().count == 201)
        #expect(transport.requests.count == 3)
    }

    @Test(arguments: [(204, ""), (200, #"{"items":[]}"#)])
    func onlyNoContentOrAnEmptyItemsArrayIsEmpty(status: Int, body: String) async throws {
        let (service, _) = makeManuscriptsService { _ in response(status, body) }
        #expect(try await service.manuscripts().isEmpty)
        #expect(try await service.chapters(novelId: "n1").isEmpty)
    }

    @Test(arguments: ["", "null", "{}", #"{"items":null}"#, "<html>oops</html>", #"{"items":[{"id":1}]}"#])
    func anyOtherBodyIsMalformed(body: String) async {
        let (service, _) = makeManuscriptsService { _ in response(200, body) }
        await #expect(throws: ManuscriptRequestError(.invalidResponse)) { try await service.manuscripts() }
        await #expect(throws: ManuscriptRequestError(.invalidResponse)) { try await service.chapters(novelId: "n1") }
    }

    @Test func sortsChaptersByDisplayOrder() async throws {
        let (service, _) = makeManuscriptsService { _ in
            response(200, #"{"items":[\#(chapterJSON("b", order: 2)),\#(chapterJSON("a", order: 1))]}"#)
        }
        #expect(try await service.chapters(novelId: "n1").map(\.chapterId) == ["a", "b"])
    }

    @Test func createsWithTheFormBody() async throws {
        let (service, transport) = makeManuscriptsService { _ in response(201, manuscriptJSON) }
        let form = NovelForm(title: "  The River Road ", synopsis: " ", genres: ["fantasy"], tags: ["river"])
        _ = try await service.create(body: form.createBody())
        let request = try #require(transport.requests.first)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.path == "/manuscripts")
        #expect(bodyText(request)
            == #"{"completionStatus":"ongoing","genres":["fantasy"],"tags":["river"],"title":"The River Road"}"#)
    }

    @Test func patchesOnlyChangedFieldsWithNullClears() async throws {
        let (service, transport) = makeManuscriptsService { _ in response(200, manuscriptJSON) }
        _ = try await service.update("n1", body: ["isbn": .null, "title": .string("New")])
        let request = try #require(transport.requests.first)
        #expect(request.httpMethod == "PATCH")
        #expect(bodyText(request) == #"{"isbn":null,"title":"New"}"#)
    }

    @Test func passesTheRejectedField() async {
        let (service, _) = makeManuscriptsService { _ in
            response(400, #"{"error":"validation_error","message":"Use at most 3 genres.","field":"genres"}"#)
        }
        await #expect(throws: ManuscriptRequestError(.status(400, message: "Use at most 3 genres."), field: "genres")) {
            try await service.create(body: NovelForm(title: "T").createBody())
        }
    }

    @Test func sendsTheChapterRoutes() async throws {
        let chapter = chapterJSON("c1", order: 1, status: "published")
        let (service, transport) = makeManuscriptsService { request in
            request.httpMethod == "DELETE" ? response(204) : response(200, chapter)
        }
        _ = try await service.publish(novelId: "n 1", chapterId: "c1")
        _ = try await service.unpublish(novelId: "n1", chapterId: "c1")
        try await service.deleteChapter(novelId: "n1", chapterId: "c1")
        try await service.delete("n1")
        let paths = transport.requests.map { "\($0.httpMethod ?? "") \($0.url?.path ?? "")" }
        #expect(paths == [
            "POST /manuscripts/n 1/chapters/c1/publish",
            "POST /manuscripts/n1/chapters/c1/unpublish",
            "DELETE /manuscripts/n1/chapters/c1",
            "DELETE /manuscripts/n1"
        ])
    }

    @Test func reorderSendsEveryIdAndToleratesAnUnreadableReply() async throws {
        let (service, transport) = makeManuscriptsService { _ in response(200, "{}") }
        let reply = try await service.reorder(novelId: "n1", chapterIds: ["b", "a"])
        #expect(reply == nil)
        let request = try #require(transport.requests.first)
        #expect(request.httpMethod == "PUT")
        #expect(request.url?.path == "/manuscripts/n1/chapters/order")
        #expect(bodyText(request) == #"{"chapterIds":["b","a"]}"#)
    }

    @Test func aRefusedReorderIsAnError() async {
        let (service, _) = makeManuscriptsService { _ in
            response(400, #"{"error":"validation_error","message":"List every chapter.","field":"chapterIds"}"#)
        }
        let refused = ManuscriptRequestError(.status(400, message: "List every chapter."), field: "chapterIds")
        await #expect(throws: refused) {
            _ = try await service.reorder(novelId: "n1", chapterIds: ["a"])
        }
    }

    @Test func newChapterPostsAnEmptyObject() async throws {
        let (service, transport) = makeManuscriptsService { _ in response(201, chapterJSON("c9", order: 3)) }
        let chapter = try await service.createChapter(novelId: "n1")
        #expect(chapter.chapterId == "c9")
        #expect(bodyText(try #require(transport.requests.first)) == "{}")
    }

    @Test func anEmptyObjectAnswerIsMalformed() async {
        let (service, _) = makeManuscriptsService { _ in response(204) }
        await #expect(throws: ManuscriptRequestError(.invalidResponse)) { try await service.manuscript("n1") }
    }
}

struct ManuscriptCoverTests {
    private let base = URL(string: "http://localhost:8000")!

    @Test func anUnpublishedUploadNeedsTheOwnerRoute() {
        let novel = Manuscript(id: "n1", title: "T", coverUrl: "https://x.test/c.jpg",
                               coverImageUrl: "/covers/n1/ab.webp")
        #expect(ManuscriptCoverSource(novel, novelsBaseURL: base) == .owner(novelId: "n1", path: "/covers/n1/ab.webp"))
    }

    @Test func aPublicUploadUsesThePublicURLWithoutAToken() {
        let novel = Manuscript(id: "n1", title: "T", isPublished: true, coverImageUrl: "/covers/n1/ab.webp")
        #expect(ManuscriptCoverSource(novel, novelsBaseURL: base)
            == .image(URL(string: "http://localhost:8000/covers/n1/ab.webp")!))
    }

    @Test func externalCoversMustBeHTTPS() {
        #expect(ManuscriptCoverSource(Manuscript(id: "n1", title: "T", coverUrl: "http://x.test/c.jpg"),
                                      novelsBaseURL: base) == .generated)
        #expect(ManuscriptCoverSource(Manuscript(id: "n1", title: "T", coverUrl: "https://x.test/c.jpg"),
                                      novelsBaseURL: base) == .image(URL(string: "https://x.test/c.jpg")!))
    }

    @Test func theOwnerCoverCarriesTheTokenAndA404IsNone() async throws {
        let (service, transport) = makeManuscriptsService { request in
            request.url?.path == "/manuscripts/n1/cover" ? response(200, "PNGDATA") : response(404)
        }
        #expect(try await service.ownerCover(novelId: "n1") == Data("PNGDATA".utf8))
        #expect(try await service.ownerCover(novelId: "n2") == nil)
        #expect(transport.requests.first?.value(forHTTPHeaderField: "Authorization")?.hasPrefix("Bearer ") == true)
    }
}
