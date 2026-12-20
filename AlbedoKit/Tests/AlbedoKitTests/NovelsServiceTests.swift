@testable import AlbedoKit
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing

/// A novels service signed in as a reader, answering with `handler`.
func makeNovelsService(_ handler: @escaping StubTransport.Handler) -> (NovelsService, StubTransport) {
    let transport = StubTransport(handler)
    let access = makeAccessToken()
    let store = InMemoryTokenStore(StoredTokens(
        accessToken: access,
        refreshToken: "refresh",
        expiresAt: Date().addingTimeInterval(3600)
    ))
    let sessions = SessionManager(configuration: testConfiguration, transport: transport, store: store)
    return (NovelsService(configuration: testConfiguration, session: sessions), transport)
}

let novelJSON = #"""
{"id":"n1","title":"The River Road","authorId":"ana","authorName":"Ana Perera","status":"published",
"synopsis":"Line one.\nLine two.","coverUrl":null,"coverImageUrl":"/covers/n1/abc123.webp",
"genres":["fantasy"],"tags":["river"],"completionStatus":"ongoing","publishedChapterCount":3,
"latestChapterPublishedAt":"2026-12-19T10:00:00.123456+00:00","favoriteCount":4,"inLibrary":true,
"progress":{"novelId":"n1","chapterId":"c2","chapterNumber":2,"position":0.5,"updatedAt":"2026-12-19T11:00:00+00:00"}}
"""#

struct CatalogQueryTests {
    private func query(_ filters: CatalogFilters, offset: Int = 0) -> [String: String] {
        Dictionary(uniqueKeysWithValues: filters.queryItems(offset: offset).map { ($0.name, $0.value ?? "") })
    }

    @Test func leavesOutUnsetFilters() {
        #expect(query(CatalogFilters()) == ["sort": "updated", "limit": "20", "offset": "0"])
    }

    @Test func sendsEveryFilter() {
        let filters = CatalogFilters(query: "  river road ", genre: "fantasy", status: .hiatus, sort: .popular)
        #expect(query(filters, offset: 40) == [
            "q": "river road", "genre": "fantasy", "status": "hiatus", "sort": "popular", "limit": "20", "offset": "40"
        ])
    }

    @Test func limitsSearchAndOffset() {
        let filters = CatalogFilters(query: String(repeating: "අ", count: 150))
        let sent = query(filters, offset: 500_000)
        #expect(sent["q"]?.count == 100)
        #expect(sent["offset"] == "100000")
        #expect(query(CatalogFilters(query: "   ")) ["q"] == nil)
    }

    @Test func knowsWhenFiltered() {
        #expect(!CatalogFilters(sort: .title).isFiltered)
        #expect(CatalogFilters(query: "x").isFiltered)
        #expect(CatalogFilters(genre: "fantasy").isFiltered)
        #expect(CatalogFilters(status: .completed).isFiltered)
        #expect(CatalogFilters(query: "x", genre: "g", sort: .new).cleared == CatalogFilters(sort: .new))
    }

    @Test func encodesTheRequestURL() {
        let (service, _) = makeNovelsService { _ in response(200) }
        let request = service.catalogRequest(CatalogFilters(query: "සිත් & co", genre: "slice-of-life"), offset: 20)
        #expect(request.url?.absoluteString == "http://localhost:8000/novels?q=%E0%B7%83%E0%B7%92%E0%B6%AD%E0%B7%8A"
            + "%20%26%20co&genre=slice-of-life&sort=updated&limit=20&offset=20")
        #expect(service.url(["novels", "a/b", "chapters"]).path(percentEncoded: true) == "/novels/a%2Fb/chapters")
    }
}

struct CatalogFeedTests {
    private func novel(_ id: String) -> Novel {
        Novel(id: id, title: "Novel \(id)")
    }

    @Test func loadsPagesUntilTheTotal() throws {
        var feed = CatalogFeed()
        #expect(feed.phase == .loading)
        let first = feed.reload(CatalogFilters())
        #expect(first.offset == 0)
        #expect(feed.loadMore() == nil)
        feed.receive(NovelPage(items: (1...20).map { novel("\($0)") }, total: 25, offset: 0), for: first)
        #expect(feed.phase == .ready)
        #expect(feed.hasMore)
        let next = feed.loadMore()
        let second = try #require(next)
        #expect(second.offset == 20)
        // Novel 20 moved onto the next page meanwhile: it is not shown twice.
        feed.receive(NovelPage(items: (20...25).map { novel("\($0)") }, total: 25, offset: 20), for: second)
        #expect(feed.items.count == 25)
        #expect(!feed.hasMore)
    }

    @Test func isEmptyOnlyAfterAnAnswer() {
        var feed = CatalogFeed()
        let request = feed.reload(CatalogFilters(query: "none"))
        #expect(feed.phase == .loading)
        feed.receive(NovelPage(items: [], total: 0, offset: 0), for: request)
        #expect(feed.phase == .empty)
    }

    @Test func showsErrorsInsteadOfEmpty() {
        var feed = CatalogFeed()
        let request = feed.reload(CatalogFilters())
        #expect(feed.fail(CatalogRequestError(.invalidResponse), for: request) == .show)
        #expect(feed.phase == .error(.malformed))
    }

    @Test func ignoresAnswersToOldRequests() {
        var feed = CatalogFeed()
        let old = feed.reload(CatalogFilters(query: "a"))
        let current = feed.reload(CatalogFilters(query: "ab"))
        feed.receive(NovelPage(items: [novel("old")], total: 1, offset: 0), for: old)
        #expect(feed.phase == .loading)
        #expect(feed.fail(CatalogRequestError(.unreachable), for: old) == .ignored)
        feed.receive(NovelPage(items: [novel("new")], total: 1, offset: 0), for: current)
        #expect(feed.items.map(\.id) == ["new"])
    }

    @Test func dropsARejectedGenre() {
        var feed = CatalogFeed()
        let request = feed.reload(CatalogFilters(query: "x", genre: "gone"))
        let rejected = CatalogRequestError(.status(400, message: "Unknown genre"), field: "genre")
        let outcome = feed.fail(rejected, for: request)
        #expect(outcome == .retry(CatalogFilters(query: "x")))
    }

    @Test func endsTheListAtARejectedOffset() throws {
        var feed = CatalogFeed()
        let first = feed.reload(CatalogFilters())
        feed.receive(NovelPage(items: [novel("1")], total: 500, offset: 0), for: first)
        let next = feed.loadMore()
        let more = try #require(next)
        let outcome = feed.fail(CatalogRequestError(.status(400, message: ""), field: "offset"), for: more)
        #expect(outcome == .ignored)
        #expect(!feed.hasMore)
        #expect(feed.phase == .ready)
    }

    @Test func refreshKeepsTheRowsUntilItAnswers() {
        var feed = CatalogFeed()
        let first = feed.reload(CatalogFilters())
        feed.receive(NovelPage(items: [novel("1"), novel("2")], total: 2, offset: 0), for: first)
        let refresh = feed.refresh()
        #expect(feed.items.count == 2)
        #expect(feed.phase == .ready)
        feed.receive(NovelPage(items: [novel("3")], total: 1, offset: 0), for: refresh)
        #expect(feed.items.map(\.id) == ["3"])
    }

    @Test func aFailedRefreshKeepsTheRows() {
        var feed = CatalogFeed()
        let first = feed.reload(CatalogFilters())
        feed.receive(NovelPage(items: [novel("1")], total: 1, offset: 0), for: first)
        let refresh = feed.refresh()
        #expect(feed.fail(CatalogRequestError(.unreachable), for: refresh) == .show)
        #expect(feed.phase == .ready)
        #expect(feed.refreshError == .unreachable)
        #expect(feed.error == nil)
    }

    @Test func aCancelledRequestShowsNoErrorAndCanLoadAgain() {
        var feed = CatalogFeed()
        let request = feed.reload(CatalogFilters(query: "a"))
        #expect(!feed.needsLoad)
        feed.cancel(request)
        #expect(feed.error == nil)
        #expect(feed.needsLoad)
        #expect(feed.phase == .loading)
        let again = feed.reload(feed.filters)
        feed.receive(NovelPage(items: [], total: 0, offset: 0), for: again)
        #expect(!feed.needsLoad)
        #expect(feed.phase == .empty)
    }

    @Test func keepsRowsWhenALaterPageFails() throws {
        var feed = CatalogFeed()
        let first = feed.reload(CatalogFilters())
        feed.receive(NovelPage(items: [novel("1")], total: 2, offset: 0), for: first)
        let next = feed.loadMore()
        let more = try #require(next)
        #expect(feed.fail(CatalogRequestError(.unreachable), for: more) == .show)
        #expect(feed.phase == .ready)
        #expect(feed.moreError == .unreachable)
        #expect(feed.loadMore()?.offset == 1)
    }
}

struct NovelsServiceTests {
    @Test func readsACatalogPage() async throws {
        let (service, transport) = makeNovelsService { _ in
            response(200, #"{"items":[\#(novelJSON)],"total":41,"limit":20,"offset":20}"#)
        }
        let page = try await service.novels(CatalogFilters(), offset: 20)
        #expect(page.total == 41)
        #expect(page.items.first?.title == "The River Road")
        #expect(transport.requests.first?.value(forHTTPHeaderField: "Authorization")?.hasPrefix("Bearer ") == true)
    }

    @Test(arguments: [
        #"<html>Bad gateway</html>"#, #"[]"#, #"{"novels":[]}"#, #"{"items":{}}"#, #"{"items":[{"title":"No id"}]}"#
    ])
    func treatsMalformedListsAsErrors(body: String) async {
        let (service, _) = makeNovelsService { _ in response(200, body) }
        await #expect(throws: CatalogRequestError(.invalidResponse)) {
            try await service.novels(CatalogFilters(), offset: 0)
        }
    }

    @Test func treatsNoBodyAsAnEmptyList() async throws {
        let (service, _) = makeNovelsService { _ in response(204) }
        let page = try await service.novels(CatalogFilters(), offset: 0)
        #expect(page.items.isEmpty)
        #expect(page.total == 0)
    }

    @Test(arguments: ["", "  \n"])
    func treatsAnEmptyOKBodyAsAnError(body: String) async {
        let (service, _) = makeNovelsService { _ in response(200, body) }
        await #expect(throws: CatalogRequestError(.invalidResponse)) {
            try await service.novels(CatalogFilters(), offset: 0)
        }
        await #expect(throws: APIError.invalidResponse) { try await service.genres() }
    }

    @Test func treatsAJSONNullAsAnError() async {
        let (service, _) = makeNovelsService { _ in response(200, "null") }
        await #expect(throws: APIError.invalidResponse) { try await service.genres() }
    }

    @Test func treatsA204AndAnEmptyItemsArrayAsEmpty() async throws {
        let (noContent, _) = makeNovelsService { _ in response(204) }
        #expect(try await noContent.genres().isEmpty)
        let (emptyItems, _) = makeNovelsService { _ in response(200, #"{"items":[]}"#) }
        #expect(try await emptyItems.genres().isEmpty)
    }

    @Test func countsItemsWithoutATotal() async throws {
        let (service, _) = makeNovelsService { _ in response(200, #"{"items":[\#(novelJSON)],"total":"many"}"#) }
        #expect(try await service.novels(CatalogFilters(), offset: 0).total == 1)
    }

    @Test func passesTheRejectedField() async {
        let (service, _) = makeNovelsService { _ in
            response(400, #"{"error":"validation_error","message":"Unknown genre: x","field":"genre"}"#)
        }
        await #expect(throws: CatalogRequestError(.status(400, message: "Unknown genre: x"), field: "genre")) {
            try await service.novels(CatalogFilters(genre: "x"), offset: 0)
        }
    }

    @Test func readsANovelWithProgress() async throws {
        let (service, _) = makeNovelsService { _ in response(200, novelJSON) }
        let novel = try await service.novel("n1")
        #expect(novel.inLibrary)
        #expect(novel.progress?.chapterId == "c2")
        #expect(novel.progress?.position == 0.5)
        #expect(novel.authorLabel == "Ana Perera")
        #expect(novel.completionStatus == .ongoing)
    }

    @Test func toleratesMissingOptionalFields() async throws {
        let (service, _) = makeNovelsService { _ in
            response(200, #"{"id":7,"title":"Bare","completionStatus":"unknown","favoriteCount":-3,"progress":null}"#)
        }
        let novel = try await service.novel("7")
        #expect(novel.id == "7")
        #expect(novel.synopsis.isEmpty)
        #expect(novel.genres.isEmpty)
        #expect(novel.completionStatus == nil)
        #expect(novel.favoriteCount == 0)
        #expect(novel.progress == nil)
        #expect(novel.authorLabel == nil)
    }

    @Test func mapsAMissingNovel() async {
        let (service, _) = makeNovelsService { _ in
            response(404, #"{"error":"not_found","message":"Novel not found."}"#)
        }
        do {
            _ = try await service.novel("gone")
            Issue.record("Expected an error")
        } catch {
            #expect(ContentError(error) == .notFound)
        }
    }

    @Test func sortsChaptersAndReadsContent() async throws {
        let (service, transport) = makeNovelsService { request in
            if request.url?.path == "/novels/n1/chapters" {
                return response(200, #"{"items":[{"chapterId":"c2","title":"Two","number":2},"#
                    + #"{"chapterId":"c1","title":"One","number":1,"wordCount":120}]}"#)
            }
            return response(200, #"{"novelTitle":"The River Road","chapterId":"c2","title":"Two","number":2,"#
                + #""totalPublishedChapters":2,"previousChapterId":"c1","nextChapterId":null,"body":"Hi.\n\nBye."}"#)
        }
        #expect(try await service.chapters(novelId: "n1").map(\.number) == [1, 2])
        let content = try await service.chapter(novelId: "n1", chapterId: "c2")
        #expect(ChapterNavigation(content).isLatest)
        #expect(ChapterNavigation(content).previousChapterId == "c1")
        #expect(transport.requests.last?.url?.path == "/novels/n1/chapters/c2")
    }

    @Test func rejectsAChapterWithoutABody() async {
        let (service, _) = makeNovelsService { _ in
            response(200, #"{"chapterId":"c1","title":"One","number":1,"totalPublishedChapters":1}"#)
        }
        await #expect(throws: APIError.invalidResponse) { try await service.chapter(novelId: "n1", chapterId: "c1") }
    }

    @Test(arguments: [204, 404])
    func readsNoProgress(status: Int) async throws {
        let (service, _) = makeNovelsService { _ in response(status) }
        #expect(try await service.progress(novelId: "n1") == nil)
    }

    @Test func readsProgress() async throws {
        let (service, _) = makeNovelsService { _ in
            response(200, #"{"novelId":"n1","chapterId":"c3","chapterNumber":3,"position":null,"updatedAt":"x"}"#)
        }
        let progress = try await service.progress(novelId: "n1")
        #expect(progress?.chapterId == "c3")
        #expect(progress?.position == nil)
    }

    @Test func treatsAnUnreadableProgressAsAnError() async {
        let (service, _) = makeNovelsService { _ in response(200, "<html></html>") }
        await #expect(throws: APIError.invalidResponse) { try await service.progress(novelId: "n1") }
        let (failing, _) = makeNovelsService { _ in response(500) }
        await #expect(throws: APIError.status(500, message: "")) { try await failing.progress(novelId: "n1") }
    }

    @Test func savesProgress() async throws {
        let (service, transport) = makeNovelsService { _ in response(200, "{}") }
        try await service.saveProgress(ProgressInput(novelId: "n1", chapterId: "c2", position: 0.25))
        try await service.saveProgress(ProgressInput(novelId: "n1", chapterId: "c3", position: nil))
        let requests = transport.requests(to: "/novels/n1/progress")
        #expect(requests.map(\.httpMethod) == ["PUT", "PUT"])
        #expect(jsonBody(requests[0])["chapterId"] as? String == "c2")
        #expect(jsonBody(requests[0])["position"] as? Double == 0.25)
        #expect(jsonBody(requests[1])["position"] is NSNull)
    }

    @Test func togglesTheLibrary() async throws {
        let (service, transport) = makeNovelsService { request in
            response(request.httpMethod == "DELETE" ? 204 : 200)
        }
        try await service.setInLibrary(true, novelId: "n1")
        try await service.setInLibrary(false, novelId: "n1")
        #expect(transport.requests(to: "/library/n1/favorite").map(\.httpMethod) == ["PUT", "DELETE"])
    }

    @Test func readsGenresStrictly() async throws {
        let (service, _) = makeNovelsService { _ in response(200, #"{"items":[{"slug":"fantasy","name":"Fantasy"}]}"#) }
        #expect(try await service.genres() == [Genre(slug: "fantasy", name: "Fantasy")])
        let (broken, _) = makeNovelsService { _ in response(200, #"{"genres":[]}"#) }
        await #expect(throws: APIError.invalidResponse) { try await broken.genres() }
    }
}

struct ContentErrorTests {
    @Test func mapsAPIErrors() {
        #expect(ContentError(.status(404, message: "")) == .notFound)
        #expect(ContentError(.status(403, message: "")) == .forbidden)
        #expect(ContentError(.unreachable) == .unreachable)
        #expect(ContentError(.invalidResponse) == .malformed)
        #expect(ContentError(.signedOut) == .signedOut)
        #expect(ContentError(.status(503, message: "Down")) == .server(status: 503, message: "Down"))
        #expect(!ContentError.notFound.isRetryable)
        #expect(ContentError.malformed.isRetryable)
    }
}
