@testable import AlbedoKit
import Foundation
import Testing

private func chapter(_ id: String, _ order: Int, _ status: ChapterStatus = .draft) -> ManuscriptChapter {
    ManuscriptChapter(chapterId: id, title: "Chapter \(id)", displayOrder: order, status: status)
}

private let novel = Manuscript(id: "n1", title: "The River Road")

struct WriterHomeStateTests {
    @Test func phasesAreDistinctAndRefreshKeepsRows() {
        var state = WriterHomeState()
        #expect(state.phase == .loading)
        var request = state.load()
        state.fail(.unreachable, for: request)
        #expect(state.phase == .error(.unreachable))
        request = state.load()
        state.receive([], for: request)
        #expect(state.phase == .empty)
        request = state.load()
        #expect(state.phase == .empty)
        state.receive([novel, novel], for: request)
        #expect(state.items.count == 1)
        request = state.load()
        state.fail(.status(500, message: ""), for: request)
        #expect(state.phase == .ready)
        #expect(state.refreshError == .server(status: 500, message: ""))
    }

    @Test func dropsStaleAnswersAndCancelsSilently() {
        var state = WriterHomeState()
        let old = state.load()
        let new = state.load()
        state.receive([novel], for: old)
        #expect(state.items.isEmpty)
        state.cancel(new)
        #expect(!state.isLoading && state.error == nil)
        state.upsert(novel)
        #expect(state.phase == .ready)
        state.remove("n1")
        #expect(state.phase == .empty)
    }
}

struct NovelDashboardStateTests {
    private func loaded(_ chapters: [ManuscriptChapter], novel: Manuscript = novel) -> NovelDashboardState {
        var state = NovelDashboardState()
        let request = state.load()
        let receipt = state.receive(novel: novel, chapters: chapters, for: request)
        #expect(receipt == .shown)
        return state
    }

    @Test func phases() {
        var state = NovelDashboardState()
        let request = state.load()
        #expect(state.phase == .loading)
        state.fail(.status(404, message: ""), for: request)
        #expect(state.phase == .error(.notFound))
        #expect(loaded([]).phase == .empty)
        #expect(loaded([chapter("a", 1)]).phase == .ready)
    }

    @Test func aFailedRefreshKeepsThePageButA404ClearsIt() {
        var state = loaded([chapter("a", 1)])
        var request = state.load()
        state.fail(.unreachable, for: request)
        #expect(state.phase == .ready && state.refreshError == .unreachable)
        request = state.load()
        state.fail(.status(404, message: ""), for: request)
        #expect(state.novel == nil && state.phase == .error(.notFound))
    }

    @Test func reorderAppliesAtOnceAndRollsBackWhenRefused() throws {
        var state = loaded([chapter("a", 1), chapter("b", 2), chapter("c", 3)])
        let result1 = state.move(from: 0, to: 2)
        let reorder = try #require(result1)
        #expect(reorder.chapterIds == ["b", "c", "a"])
        #expect(state.chapters.map(\.displayOrder) == [1, 2, 3])
        let result2 = state.move(from: 1, to: 0)
        #expect(result2 == nil)
        state.reorderFailed(reorder, error: .status(400, message: "Refused."))
        #expect(state.chapters.map(\.chapterId) == ["a", "b", "c"])
        #expect(state.notice == .reorderFailed(.server(status: 400, message: "Refused.")))
        #expect(state.isIdle)
    }

    @Test func reorderKeepsTheSentOrderWhenTheReplyIsIncomplete() throws {
        var state = loaded([chapter("a", 1), chapter("b", 2)])
        let result3 = state.move(from: 1, to: 0)
        let reorder = try #require(result3)
        state.reorderSucceeded(reorder, reply: [chapter("b", 1)])
        #expect(state.chapters.map(\.chapterId) == ["b", "a"])
        #expect(state.notice == .moved(title: "Chapter b", position: 1))
    }

    @Test func aLoadDuringAReorderKeepsTheNewOrderAndOlderAnswersReload() throws {
        var state = loaded([chapter("a", 1), chapter("b", 2)])
        let request = state.load()
        let result4 = state.move(from: 1, to: 0)
        let reorder = try #require(result4)
        // The answer was read before the reorder: the order on screen stays.
        let during = state.receive(novel: novel, chapters: [chapter("a", 1), chapter("b", 2)], for: request)
        #expect(during == .shown)
        #expect(state.chapters.map(\.chapterId) == ["b", "a"])
        let before = state.load()
        state.reorderSucceeded(reorder, reply: nil)
        let result5 = state.receive(novel: novel, chapters: [chapter("a", 1), chapter("b", 2)], for: before)
        #expect(result5 == .loadAgain)
        #expect(state.chapters.map(\.chapterId) == ["b", "a"])
    }

    @Test func anOlderAnswerIsDroppedNotShown() {
        var state = loaded([chapter("a", 1)])
        let older = state.load()
        let newer = state.load()
        let renamed = Manuscript(id: "n1", title: "Renamed")
        let shown = state.receive(novel: renamed, chapters: [chapter("a", 1)], for: newer)
        #expect(shown == .shown)
        let dropped = state.receive(novel: novel, chapters: [], for: older)
        #expect(dropped == .dropped)
        #expect(state.novel?.title == "Renamed" && state.chapters.count == 1)
    }

    @Test func publishIsRefusedWhileTakenDown() {
        let takenDown = Manuscript(id: "n1", title: "T", isPublished: true,
                                   moderation: Moderation(state: "taken_down", reason: "Spam"))
        var state = loaded([chapter("a", 1), chapter("b", 2, .published)], novel: takenDown)
        #expect(state.isTakenDown)
        let result6 = state.start(.publish, chapterId: "a")
        #expect(result6 == nil)
        let result7 = state.start(.unpublish, chapterId: "b")
        #expect(result7 != nil)
    }

    @Test func oneActionAtATimeAndFailuresAreNotDone() {
        var state = loaded([chapter("a", 1), chapter("b", 2)])
        let result8 = state.start(.publish, chapterId: "a")
        #expect(result8 != nil)
        let result9 = state.start(.delete, chapterId: "b")
        #expect(result9 == nil)
        let result10 = state.move(from: 0, to: 1)
        #expect(result10 == nil)
        state.failed(.publish, chapterId: "a", error: ManuscriptRequestError(.status(409, message: "Taken down")))
        #expect(state.notice == .failed(.publish, title: "Chapter a", .takenDown))
        #expect(state.chapters[0].status == .draft)
        _ = state.start(.publish, chapterId: "a")
        state.failed(.publish, chapterId: "a",
                     error: ManuscriptRequestError(.status(400, message: "Blank"), field: "body"))
        #expect(state.notice == .failed(.publish, title: "Chapter a", .blankBody))
    }

    @Test func successUpdatesTheChapterAndDeleteRenumbers() {
        var state = loaded([chapter("a", 1), chapter("b", 2), chapter("c", 3)])
        _ = state.start(.publish, chapterId: "b")
        state.succeeded(.publish, chapterId: "b", updated: chapter("b", 2, .published))
        #expect(state.chapters[1].status == .published)
        #expect(state.notice == .done(.publish, title: "Chapter b"))
        #expect(state.readerNumber(of: "c") == 2)
        _ = state.start(.delete, chapterId: "a")
        state.succeeded(.delete, chapterId: "a", updated: nil)
        #expect(state.chapters.map(\.chapterId) == ["b", "c"])
        #expect(state.chapters.map(\.displayOrder) == [1, 2])
    }

    @Test func aCancelledActionClaimsNothing() {
        var state = loaded([chapter("a", 1)])
        _ = state.start(.unpublish, chapterId: "a")
        #expect(state.busyChapterId == nil)
        _ = state.start(.delete, chapterId: "a")
        state.cancelled(chapterId: "a")
        #expect(state.notice == nil && state.isIdle && state.chapters.count == 1)
    }

    @Test func newChapterIsAddedOnce() {
        var state = loaded([chapter("a", 1)])
        let result11 = state.startCreating()
        #expect(result11)
        let result12 = state.startCreating()
        #expect(!result12)
        state.created(chapter("b", 2))
        state.created(chapter("b", 2))
        #expect(state.chapters.map(\.chapterId) == ["a", "b"])
        let result13 = state.startCreating()
        #expect(result13)
        state.createFailed(.unreachable)
        #expect(state.notice == .createFailed(.unreachable))
    }
}
