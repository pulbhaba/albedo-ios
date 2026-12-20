@testable import AlbedoKit
import Foundation
import Testing

private func row(_ id: String) -> LibraryNovel {
    LibraryNovel(novel: Novel(id: id, title: "Novel \(id)", publishedChapterCount: 5))
}

struct LibraryStateTests {
    private func loaded(_ ids: [String]) -> LibraryState {
        var state = LibraryState()
        let request = state.load()
        let stale1 = state.receive(ids.map { row($0) }, for: request)
        #expect(!stale1)
        return state
    }

    // MARK: Phases

    @Test func phasesAreDistinct() {
        var state = LibraryState()
        #expect(state.phase == .loading)
        var request = state.load()
        #expect(state.phase == .loading)
        state.fail(.unreachable, for: request)
        #expect(state.phase == .error(.unreachable))
        request = state.load()
        #expect(state.phase == .loading)
        let stale2 = state.receive([], for: request)
        #expect(!stale2)
        #expect(state.phase == .empty)
        request = state.load()
        let stale3 = state.receive([row("n1")], for: request)
        #expect(!stale3)
        #expect(state.phase == .ready)
    }

    @Test func aFailedRefreshKeepsTheRowsWithANotice() {
        var state = loaded(["n1", "n2"])
        let request = state.load()
        #expect(state.phase == .ready)
        state.fail(.status(500, message: ""), for: request)
        #expect(state.phase == .ready)
        #expect(state.items.map(\.id) == ["n1", "n2"])
        #expect(state.refreshError == .server(status: 500, message: ""))
        let again = state.load()
        let stale4 = state.receive([row("n1")], for: again)
        #expect(!stale4)
        #expect(state.refreshError == nil)
    }

    @Test func aCancelledLoadShowsNoError() {
        var state = LibraryState()
        let request = state.load()
        state.cancel(request)
        #expect(state.error == nil)
        #expect(!state.isLoading)
        #expect(state.phase == .loading)
    }

    @Test func dropsStaleAnswers() {
        var state = LibraryState()
        let old = state.load()
        let new = state.load()
        let stale5 = state.receive([row("new")], for: new)
        #expect(!stale5)
        let stale6 = state.receive([row("old")], for: old)
        #expect(!stale6)
        state.fail(.unreachable, for: old)
        #expect(state.items.map(\.id) == ["new"])
        #expect(state.refreshError == nil)
    }

    @Test func skipsDuplicateRows() {
        let state = loaded(["n1", "n1", "n2"])
        #expect(state.items.map(\.id) == ["n1", "n2"])
    }

    // MARK: Removal

    @Test func removesAtOnceAndOffersUndoOnceConfirmed() {
        var state = loaded(["n1", "n2", "n3"])
        let removed7 = state.remove("n2")
        #expect(removed7?.id == "n2")
        #expect(state.items.map(\.id) == ["n1", "n3"])
        #expect(state.undo == nil)
        #expect(!state.canRemove)
        state.removeSucceeded("n2")
        #expect(state.undo?.item.id == "n2")
        #expect(state.canRemove)
    }

    @Test func aFailedRemovalRestoresTheRowWhereItWasWithAMessage() {
        var state = loaded(["n1", "n2", "n3"])
        _ = state.remove("n2")
        state.removeFailed("n2", error: .unreachable)
        #expect(state.items.map(\.id) == ["n1", "n2", "n3"])
        #expect(state.actionError == .remove(title: "Novel n2", error: .unreachable))
        #expect(state.undo == nil)
        #expect(state.canRemove)
    }

    @Test func neverRemovesTwice() {
        var state = loaded(["n1", "n2"])
        let removed8 = state.remove("n1")
        #expect(removed8 != nil)
        let removed9 = state.remove("n1")
        #expect(removed9 == nil)
        let removed10 = state.remove("n2")
        #expect(removed10 == nil)
        let removed11 = state.remove("missing")
        #expect(removed11 == nil)
        state.removeSucceeded("n1")
        state.removeSucceeded("n1")
        #expect(state.items.map(\.id) == ["n2"])
    }

    @Test func undoAddsTheRowBackWhereItWas() {
        var state = loaded(["n1", "n2", "n3"])
        _ = state.remove("n2")
        state.removeSucceeded("n2")
        let undone12 = state.startUndo()
        #expect(undone12?.id == "n2")
        let undone13 = state.startUndo()
        #expect(undone13 == nil)
        #expect(!state.canRemove)
        state.undoSucceeded("n2")
        state.undoSucceeded("n2")
        #expect(state.items.map(\.id) == ["n1", "n2", "n3"])
        #expect(state.undo == nil)
        #expect(!state.isUndoing)
    }

    @Test func aFailedUndoKeepsTheOfferWithAMessage() {
        var state = loaded(["n1"])
        _ = state.remove("n1")
        state.removeSucceeded("n1")
        _ = state.startUndo()
        state.undoFailed("n1", error: .status(500, message: "Down"))
        #expect(state.items.isEmpty)
        #expect(state.undo?.item.id == "n1")
        #expect(state.actionError == .undo(title: "Novel n1", error: .server(status: 500, message: "Down")))
        let undone14 = state.startUndo()
        #expect(undone14?.id == "n1")
        state.undoSucceeded("n1")
        #expect(state.items.map(\.id) == ["n1"])
        #expect(state.actionError == nil)
    }

    @Test func leavingTheScreenDropsTheUndoOffer() {
        var state = loaded(["n1", "n2"])
        _ = state.remove("n1")
        state.removeSucceeded("n1")
        state.leave()
        #expect(state.undo == nil)
        let undone15 = state.startUndo()
        #expect(undone15 == nil)
        // Coming back shows the library as the service has it.
        let request = state.load()
        let stale16 = state.receive([row("n2")], for: request)
        #expect(!stale16)
        #expect(state.items.map(\.id) == ["n2"])
    }

    @Test func anUndoAlreadyRunningFinishesAfterLeaving() {
        var state = loaded(["n1"])
        _ = state.remove("n1")
        state.removeSucceeded("n1")
        _ = state.startUndo()
        state.leave()
        state.undoSucceeded("n1")
        #expect(state.items.map(\.id) == ["n1"])
    }

    @Test func aRowBeingRemovedStaysOffWhenALoadAnswers() {
        var state = loaded(["n1", "n2"])
        let request = state.load()
        _ = state.remove("n1")
        let stale17 = state.receive([row("n1"), row("n2")], for: request)
        #expect(!stale17)
        #expect(state.items.map(\.id) == ["n2"])
        state.removeFailed("n1", error: .unreachable)
        #expect(state.items.map(\.id) == ["n1", "n2"])
    }

    @Test func anAnswerSentBeforeAConfirmedRemovalIsLoadedAgain() {
        var state = loaded(["n1", "n2"])
        let before = state.load()
        _ = state.remove("n1")
        state.removeSucceeded("n1")
        // The service listed n1 before it removed it: do not show that answer.
        let stale18 = state.receive([row("n1"), row("n2")], for: before)
        #expect(stale18)
        #expect(state.items.map(\.id) == ["n2"])
        let after = state.load()
        let stale19 = state.receive([row("n2")], for: after)
        #expect(!stale19)
        #expect(state.items.map(\.id) == ["n2"])
    }

    @Test func anAnswerSentBeforeAConfirmedUndoIsLoadedAgain() {
        var state = loaded(["n1", "n2"])
        _ = state.remove("n1")
        state.removeSucceeded("n1")
        let before = state.load()
        _ = state.startUndo()
        // Answered while Undo runs: the removed row stays off, no duplicate later.
        let stale20 = state.receive([row("n2")], for: before)
        #expect(!stale20)
        state.undoSucceeded("n1")
        #expect(state.items.map(\.id) == ["n1", "n2"])
        let during = state.load()
        _ = state.remove("n2")
        state.removeSucceeded("n2")
        let stale21 = state.receive([row("n1"), row("n2")], for: during)
        #expect(stale21)
        #expect(state.items.map(\.id) == ["n1"])
    }

    @Test func aNewRemovalReplacesTheUndoOffer() {
        var state = loaded(["n1", "n2"])
        _ = state.remove("n1")
        state.removeSucceeded("n1")
        _ = state.remove("n2")
        #expect(state.undo == nil)
        state.removeSucceeded("n2")
        #expect(state.undo?.item.id == "n2")
        #expect(state.items.isEmpty)
        #expect(state.phase == .empty)
    }

    @Test func removingTheLastRowShowsTheEmptyState() {
        var state = loaded(["n1"])
        _ = state.remove("n1")
        #expect(state.phase == .empty)
        state.removeFailed("n1", error: .unreachable)
        #expect(state.phase == .ready)
    }

    @Test func anOpenFailureIsShownUntilDismissed() {
        var state = loaded(["n1"])
        state.openFailed(row("n1"), error: .unreachable)
        #expect(state.actionError == .open(title: "Novel n1", error: .unreachable))
        state.dismissActionError()
        #expect(state.actionError == nil)
    }
}

/// Refreshing an empty library, leaving during a removal, and where a failed removal goes back.
struct LibraryRestoreTests {
    private func loaded(_ ids: [String]) -> LibraryState {
        var state = LibraryState()
        let request = state.load()
        _ = state.receive(ids.map { row($0) }, for: request)
        return state
    }

    @Test func refreshingAnEmptyLibraryKeepsTheEmptyState() {
        var state = loaded([])
        var request = state.load()
        #expect(state.phase == .empty)
        state.fail(.unreachable, for: request)
        #expect(state.phase == .error(.unreachable))
        // Try again after an error shows loading, not a stale empty state.
        request = state.load()
        #expect(state.phase == .loading)
        let stale = state.receive([], for: request)
        #expect(!stale)
        #expect(state.phase == .empty)
    }

    @Test func aRemovalFinishingAfterLeavingOffersNoUndo() {
        var state = loaded(["n1", "n2"])
        _ = state.remove("n1")
        state.leave()
        state.removeSucceeded("n1")
        #expect(state.undo == nil)
        #expect(state.canRemove)
        #expect(state.items.map(\.id) == ["n2"])
    }

    @Test func aFailedRemovalGoesBackBeforeTheNovelThatFollowedIt() {
        var state = loaded(["n1", "n2", "n3"])
        _ = state.remove("n2")
        // A refresh lands while the DELETE runs and changes the list.
        let request = state.load()
        let stale = state.receive([row("n0"), row("n1"), row("n2"), row("n3")], for: request)
        #expect(!stale)
        #expect(state.items.map(\.id) == ["n0", "n1", "n3"])
        state.removeFailed("n2", error: .unreachable)
        #expect(state.items.map(\.id) == ["n0", "n1", "n2", "n3"])
    }

    @Test func aFailedRemovalSkipsFollowersThatAreGone() {
        var state = loaded(["n1", "n2", "n3", "n4"])
        _ = state.remove("n2")
        let request = state.load()
        let stale = state.receive([row("n1"), row("n4"), row("n5")], for: request)
        #expect(!stale)
        state.removeFailed("n2", error: .unreachable)
        #expect(state.items.map(\.id) == ["n1", "n2", "n4", "n5"])
    }

    @Test func aFailedRemovalOfTheLastRowGoesBackAtTheEnd() {
        var state = loaded(["n1", "n2"])
        _ = state.remove("n2")
        state.removeFailed("n2", error: .unreachable)
        #expect(state.items.map(\.id) == ["n1", "n2"])
    }
}
