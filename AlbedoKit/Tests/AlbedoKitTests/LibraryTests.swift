@testable import AlbedoKit
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing

private func item(
    _ id: String,
    published: Int = 5,
    progress: ReadingProgress? = nil,
    latest: LatestChapter? = nil,
    unread: Int = 0
) -> LibraryNovel {
    LibraryNovel(
        novel: Novel(id: id, title: "Novel \(id)", publishedChapterCount: published),
        progress: progress,
        latestChapter: latest,
        unreadChapterCount: unread
    )
}

private func progress(chapter: Int? = 2, updatedAt: String? = "2026-12-19T10:00:00+00:00") -> ReadingProgress {
    ReadingProgress(novelId: "n1", chapterId: "c\(chapter ?? 0)", chapterNumber: chapter, position: 0.4,
                    updatedAt: updatedAt)
}

private func latest(_ number: Int = 5, publishedAt: String? = "2026-12-20T08:00:00+00:00") -> LatestChapter {
    LatestChapter(chapterId: "c\(number)", number: number, title: "Chapter \(number)", publishedAt: publishedAt)
}

let libraryJSON = #"""
{"items":[
 {"novel":\#(novelJSON),"favoritedAt":"2026-12-01T09:00:00+00:00",
  "progress":{"novelId":"n1","chapterId":"c2","chapterNumber":2,"position":0.5,"updatedAt":"2026-12-19T11:00:00+00:00"},
  "latestChapter":{"chapterId":"c3","number":3,"title":"The Ford","publishedAt":"2026-12-20T08:00:00.5+00:00"},
  "unreadChapterCount":1},
 {"novel":{"id":7,"title":"Unstarted","publishedChapterCount":2},"favoritedAt":null,"progress":null,
  "latestChapter":null,"unreadChapterCount":2}
]}
"""#

struct LibraryItemTests {
    @Test func readsItemsWithAndWithoutProgress() throws {
        let page = try ResponseReading.page(Data(libraryJSON.utf8), status: 200, of: LibraryNovel.self)
        #expect(page.items.count == 2)
        let started = page.items[0]
        #expect(started.id == "n1")
        #expect(started.progress?.chapterId == "c2")
        #expect(started.latestChapter == LatestChapter(
            chapterId: "c3", number: 3, title: "The Ford", publishedAt: "2026-12-20T08:00:00.5+00:00"
        ))
        #expect(started.unreadChapterCount == 1)
        let reading = started.reading
        #expect(reading.state == .reading)
        #expect(reading.chapterNumber == 2)
        #expect(reading.totalChapters == 3)
        #expect(reading.continueChapterId == "c2")
        #expect(reading.hasNewChapter)

        let unstarted = page.items[1]
        #expect(unstarted.id == "7")
        #expect(unstarted.progress == nil)
        #expect(unstarted.latestChapter == nil)
        #expect(unstarted.reading == LibraryReading(unstarted))
        #expect(unstarted.reading.state == .notStarted)
        #expect(unstarted.reading.continueChapterId == nil)
        #expect(unstarted.reading.totalChapters == 2)
        #expect(unstarted.reading.unread == 2)
        #expect(!unstarted.reading.hasNewChapter)
    }

    @Test func toleratesOddOptionalFields() throws {
        let json = #"""
        {"novel":{"id":"n2","title":"Odd"},"progress":"soon","latestChapter":{"number":"x"},"unreadChapterCount":-3}
        """#
        let decoded = try JSONDecoder().decode(LibraryNovel.self, from: Data(json.utf8))
        #expect(decoded.progress == nil)
        #expect(decoded.latestChapter == nil)
        #expect(decoded.unreadChapterCount == 0)
        #expect(decoded.reading.state == .notStarted)
    }

    @Test func anItemWithoutANovelIsMalformed() {
        let json = #"{"items":[{"progress":null,"unreadChapterCount":0}]}"#
        #expect(throws: APIError.invalidResponse) {
            try ResponseReading.page(Data(json.utf8), status: 200, of: LibraryNovel.self)
        }
    }

    @Test func caughtUpWithoutUnreadChapters() {
        let reading = item("n1", progress: progress(chapter: 5), latest: latest(5), unread: 0).reading
        #expect(reading.state == .caughtUp)
        #expect(!reading.hasNewChapter)
    }

    @Test func totalFallsBackToTheLatestChapterAndNeverBelowTheReadChapter() {
        #expect(item("n1", published: 0, progress: progress(chapter: 2), latest: latest(4)).reading.totalChapters == 4)
        #expect(item("n1", published: 1, progress: progress(chapter: 3)).reading.totalChapters == 3)
        #expect(item("n1", progress: progress(chapter: nil)).reading.chapterNumber == nil)
    }

    // MARK: New chapter rule

    @Test func newChapterWhenAnUnreadChapterCameAfterTheSavedProgress() {
        let newer = item("n1", progress: progress(), latest: latest(publishedAt: "2026-12-20T08:00:00Z"), unread: 1)
        #expect(newer.reading.hasNewChapter)
    }

    @Test func noNewChapterWhenTheLatestIsOlderThanTheProgress() {
        let older = item("n1", progress: progress(updatedAt: "2026-12-20T09:00:00+00:00"),
                         latest: latest(publishedAt: "2026-12-20T08:00:00+00:00"), unread: 2)
        #expect(!older.reading.hasNewChapter)
        #expect(older.reading.state == .reading)
    }

    @Test func noNewChapterWithoutUnreadChapters() {
        let read = item("n1", progress: progress(), latest: latest(publishedAt: "2026-12-21T08:00:00Z"), unread: 0)
        #expect(!read.reading.hasNewChapter)
    }

    @Test func noNewChapterWithoutProgressOrTimes() {
        #expect(!item("n1", latest: latest(), unread: 3).reading.hasNewChapter)
        #expect(!item("n1", progress: progress(updatedAt: nil), latest: latest(), unread: 1).reading.hasNewChapter)
        #expect(!item("n1", progress: progress(), latest: latest(publishedAt: "soon"), unread: 1).reading.hasNewChapter)
        #expect(!item("n1", progress: progress(), latest: nil, unread: 1).reading.hasNewChapter)
    }

    @Test func comparesInstantsAcrossTimeZones() {
        // 10:30+05:30 is 05:00 UTC, before the 06:00 UTC progress.
        let item = item("n1", progress: progress(updatedAt: "2026-12-20T06:00:00Z"),
                        latest: latest(publishedAt: "2026-12-20T10:30:00+05:30"), unread: 1)
        #expect(!item.reading.hasNewChapter)
    }
}

struct LibraryServiceTests {
    @Test func readsTheLibrary() async throws {
        let (service, transport) = makeNovelsService { _ in response(200, libraryJSON) }
        let items = try await service.library()
        #expect(items.map(\.id) == ["n1", "7"])
        #expect(transport.requests.first?.url?.path == "/library")
        #expect(transport.requests.first?.value(forHTTPHeaderField: "Authorization")?.hasPrefix("Bearer ") == true)
    }

    @Test func noBodyIsAnEmptyLibrary() async throws {
        let (service, _) = makeNovelsService { _ in response(204) }
        #expect(try await service.library().isEmpty)
    }

    @Test(arguments: ["", #"{"novels":[]}"#, "<html>Bad gateway</html>"])
    func anUnreadableAnswerIsAnErrorNotAnEmptyLibrary(body: String) async {
        let (service, _) = makeNovelsService { _ in response(200, body) }
        await #expect(throws: APIError.invalidResponse) { try await service.library() }
    }

    @Test func mapsAForbiddenLibrary() async {
        let (service, _) = makeNovelsService { _ in response(403, #"{"error":"forbidden","message":"No."}"#) }
        await #expect(throws: APIError.status(403, message: "No.")) { try await service.library() }
    }

    @Test func startReadingUsesTheFirstPublishedChapter() async throws {
        let (service, transport) = makeNovelsService { _ in
            response(200, #"{"items":[{"chapterId":"b","number":2},{"chapterId":"a","number":1}]}"#)
        }
        #expect(try await service.firstChapterId(of: item("n1", latest: latest(3))) == "a")
        #expect(transport.requests(to: "/novels/n1/chapters").count == 1)
        // With one published chapter, the latest is chapter 1: no request.
        #expect(try await service.firstChapterId(of: item("n1", latest: latest(1))) == "c1")
        #expect(transport.requests.count == 1)
    }

    @Test func startReadingWithNoChapters() async throws {
        let (service, _) = makeNovelsService { _ in response(200, #"{"items":[]}"#) }
        #expect(try await service.firstChapterId(of: item("n1")) == nil)
    }
}
