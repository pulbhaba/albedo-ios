@testable import AlbedoKit
import Foundation
import Testing

private func user(_ name: String, roles: [Role] = [.user], enabled: Bool = true) -> AdminUser {
    AdminUser(username: name, roles: roles.map(\.rawValue), enabled: enabled)
}

private func page(_ names: [String], total: Int) -> AdminPage<AdminUser> {
    AdminPage(items: names.map { user($0) }, total: total)
}

struct AdminListStateTests {
    @Test func loadsPagesAndStopsAtTheTotal() throws {
        var state = AdminListState<AdminUser, UserFilters>(filters: UserFilters())
        #expect(state.phase == .loading)
        let first = state.reload(UserFilters())
        state.receive(page(["a", "b"], total: 3), for: first)
        #expect(state.phase == .ready)
        #expect(state.hasMore)
        let moreAnswer = state.loadMore()
        let more = try #require(moreAnswer)
        #expect(more.page == 1)
        #expect(state.loadMore() == nil)
        state.receive(page(["b", "c"], total: 3), for: more)
        #expect(state.items.map(\.username) == ["a", "b", "c"])
        #expect(!state.hasMore)
    }

    @Test func anEmptyLaterPageEndsTheList() throws {
        var state = AdminListState<AdminUser, UserFilters>(filters: UserFilters())
        let first = state.reload(UserFilters())
        state.receive(page(["a"], total: 5), for: first)
        let moreAnswer = state.loadMore()
        let more = try #require(moreAnswer)
        state.receive(page([], total: 5), for: more)
        #expect(!state.hasMore)
        #expect(state.total == 1)
    }

    @Test func onlyAnExplicitEmptyPageIsEmpty() {
        var state = AdminListState<AdminUser, UserFilters>(filters: UserFilters())
        let request = state.reload(UserFilters())
        state.fail(.invalidResponse, for: request)
        #expect(state.phase == .error(.malformed))
        let retry = state.reload(UserFilters())
        #expect(state.phase == .loading)
        state.receive(page([], total: 0), for: retry)
        #expect(state.phase == .empty)
    }

    @Test func answersToOldFiltersAreDropped() {
        var state = AdminListState<AdminUser, UserFilters>(filters: UserFilters())
        let old = state.reload(UserFilters())
        let new = state.reload(UserFilters(query: "nila"))
        state.receive(page(["old"], total: 1), for: old)
        #expect(state.phase == .loading)
        state.receive(page(["nila"], total: 1), for: new)
        #expect(state.items.map(\.username) == ["nila"])
        #expect(state.setFilters(UserFilters(query: "nila")) == nil)
    }

    @Test func aFailedRefreshKeepsTheRows() {
        var state = AdminListState<AdminUser, UserFilters>(filters: UserFilters())
        let first = state.reload(UserFilters())
        state.receive(page(["a"], total: 1), for: first)
        let refresh = state.refresh()
        #expect(state.phase == .ready)
        state.fail(.unreachable, for: refresh)
        #expect(state.items.count == 1)
        #expect(state.refreshError == .unreachable)
    }

    @Test func aCancelledLoadIsSilentAndAsksAgain() {
        var state = AdminListState<AdminUser, UserFilters>(filters: UserFilters())
        let request = state.reload(UserFilters())
        state.cancel(request)
        #expect(state.error == nil)
        #expect(state.needsLoad)
    }

    @Test func aFailedLaterPageKeepsTheRows() throws {
        var state = AdminListState<AdminUser, UserFilters>(filters: UserFilters())
        let first = state.reload(UserFilters())
        state.receive(page(["a"], total: 2), for: first)
        let moreAnswer = state.loadMore()
        let more = try #require(moreAnswer)
        state.fail(.unreachable, for: more)
        #expect(state.moreError == .unreachable)
        #expect(state.items.count == 1)
        #expect(state.loadMore() != nil)
    }

    @Test func aChangedAccountReplacesItsRow() {
        var state = AdminListState<AdminUser, UserFilters>(filters: UserFilters())
        let first = state.reload(UserFilters())
        state.receive(page(["a"], total: 1), for: first)
        state.replace(user("a", roles: [.admin]))
        #expect(state.items.first?.has(.admin) == true)
    }

    @Test func filtersTrimAndCutTheQuery() {
        #expect(UserFilters(query: "  ").isFiltered == false)
        #expect(UserFilters(query: String(repeating: "x", count: 150)).searchText.count == 100)
        #expect(UserFilters(enabled: false).isFiltered)
    }
}

struct UserDetailStateTests {
    private func loaded(_ account: AdminUser, signedIn: String = "admin") -> UserDetailState {
        var state = UserDetailState(username: account.username, signedIn: signedIn)
        let request = state.load()
        _ = state.receive(account, for: request)
        return state
    }

    @Test func grantingARoleIsSentAtOnceAndShowsOnlyTheAnswer() {
        var state = loaded(user("nila"))
        #expect(state.request(.role(.editor, granted: true)) == .send(.role(.editor, granted: true)))
        #expect(state.user?.has(.editor) == false)
        #expect(state.request(.enabled(false)) == nil)
        state.succeeded(.role(.editor, granted: true), user: user("nila", roles: [.user, .editor]))
        #expect(state.user?.has(.editor) == true)
        #expect(state.isIdle)
    }

    @Test func removingAdminAndDisablingAskFirst() {
        var state = loaded(user("root", roles: [.admin]))
        #expect(state.request(.role(.admin, granted: false)) == .confirm(.role(.admin, granted: false)))
        #expect(state.saving == nil)
        state.dismissConfirm()
        #expect(state.request(.enabled(false)) == .confirm(.enabled(false)))
        #expect(state.confirm() == .enabled(false))
        #expect(state.saving == .enabled(false))
        #expect(UserChange.enabled(true).needsConfirmation == false)
        #expect(UserChange.role(.admin, granted: true).needsConfirmation == false)
    }

    @Test func theLastAdminConflictLeavesTheAccountAndShowsTheMessage() throws {
        var state = loaded(user("root", roles: [.admin]))
        _ = state.request(.role(.admin, granted: false))
        let changeAnswer = state.confirm()
        let change = try #require(changeAnswer)
        let message = "The last enabled administrator cannot lose ROLE_ADMIN."
        state.failed(change, error: .status(409, message: message))
        #expect(state.user?.has(.admin) == true)
        #expect(state.isLastAdminError)
        #expect(state.changeError?.change == change)
        #expect(state.changeError?.error == .server(status: 409, message: message))
    }

    @Test func aSwitchSetToItsValueChangesNothing() {
        var state = loaded(user("nila"))
        #expect(state.request(.role(.user, granted: true)) == nil)
        #expect(state.request(.enabled(true)) == nil)
    }

    @Test func aLoadThatOverlappedAChangeIsSentAgain() {
        var state = loaded(user("nila"))
        let load = state.load()
        _ = state.request(.role(.editor, granted: true))
        state.succeeded(.role(.editor, granted: true), user: user("nila", roles: [.user, .editor]))
        #expect(state.receive(user("nila"), for: load) == .loadAgain)
        #expect(state.user?.has(.editor) == true)
        let again = state.load()
        #expect(state.receive(user("nila", roles: [.user, .editor]), for: again) == .shown)
    }

    @Test func aFailedRefreshKeepsTheAccountButAMissingOneIsGone() {
        var state = loaded(user("nila"))
        let refresh = state.load()
        state.fail(.unreachable, for: refresh)
        #expect(state.phase == .ready)
        #expect(state.refreshError == .unreachable)
        let again = state.load()
        state.fail(.status(404, message: ""), for: again)
        #expect(state.phase == .error(.notFound))
    }

    @Test func recognisesTheOwnAccount() {
        #expect(UserDetailState(username: "Admin", signedIn: "admin").isOwnAccount)
        #expect(!UserDetailState(username: "nila", signedIn: "admin").isOwnAccount)
        #expect(!UserDetailState(username: "nila", signedIn: nil).isOwnAccount)
    }

    @Test func aCancelledChangeClaimsNothing() {
        var state = loaded(user("nila"))
        _ = state.request(.role(.editor, granted: true))
        state.cancelled(.role(.editor, granted: true))
        #expect(state.isIdle)
        #expect(state.changeError == nil)
        #expect(state.user?.has(.editor) == false)
    }
}

struct WriterRequestsStateTests {
    private func request(_ id: String, status: RoleRequest.Status = .pending) -> WriterRequest {
        WriterRequest(id: id, username: "user\(id)", status: status)
    }

    private func loaded(_ items: [WriterRequest]) -> WriterRequestsState {
        var state = WriterRequestsState()
        let load = state.load()
        _ = state.receive(items, for: load)
        return state
    }

    @Test func approvingMovesTheRequestOutOfPending() throws {
        var state = loaded([request("1"), request("2")])
        state.startResolution(requestId: "1", approve: true)
        state.editReason("  Welcome  ")
        let submissionAnswer = state.submitResolution()
        let submission = try #require(submissionAnswer)
        #expect(submission.reason == "Welcome")
        #expect(state.busy == ["1"])
        state.startResolution(requestId: "1", approve: false)
        #expect(state.resolving == nil)
        state.resolved(submission, answer: request("1", status: .approved))
        #expect(state.items.map(\.id) == ["2"])
        #expect(state.message == .resolved(username: "user1", approved: true))
    }

    @Test func aRefusedResolutionLeavesTheRequestAndAsksForAReloadWhenResolvedElsewhere() throws {
        var state = loaded([request("1")])
        state.startResolution(requestId: "1", approve: false)
        let submissionAnswer = state.submitResolution()
        let submission = try #require(submissionAnswer)
        #expect(submission.reason == nil)
        let reload = state.resolveFailed(submission, error: .status(400, message: "Already resolved."))
        #expect(reload)
        #expect(state.items.map(\.status) == [.pending])
        #expect(state.message == .failed(username: "user1", approve: false,
                                         error: .server(status: 400, message: "Already resolved.")))
    }

    @Test func aTooLongReasonKeepsTheSheetOpen() {
        var state = loaded([request("1")])
        state.startResolution(requestId: "1", approve: true)
        state.editReason(String(repeating: "x", count: 1025))
        #expect(state.submitResolution() == nil)
        #expect(state.resolving != nil)
        state.editReason(String(repeating: "x", count: 1024))
        #expect(state.submitResolution() != nil)
    }

    @Test func onlyPendingRequestsCanBeResolved() {
        var state = WriterRequestsState()
        let select = state.select(.approved)
        #expect(select?.status == .approved)
        #expect(state.select(.approved) == nil)
        _ = state.receive([request("1", status: .approved)], for: select!)
        state.startResolution(requestId: "1", approve: false)
        #expect(state.resolving == nil)
    }

    @Test func answersForAnotherStatusAreDroppedAndOverlapsReloaded() throws {
        var state = loaded([request("1"), request("2")])
        let pending = state.load()
        let approvedAnswer = state.select(.approved)
        let approved = try #require(approvedAnswer)
        #expect(state.receive([request("1")], for: pending) == .dropped)
        #expect(state.phase == .loading)
        _ = state.receive([], for: approved)
        #expect(state.phase == .empty)

        var other = loaded([request("1"), request("2")])
        let load = other.load()
        other.startResolution(requestId: "1", approve: true)
        let submissionAnswer = other.submitResolution()
        let submission = try #require(submissionAnswer)
        other.resolved(submission, answer: request("1", status: .approved))
        #expect(other.receive([request("1"), request("2")], for: load) == .loadAgain)
    }

    @Test func theCountFollowsTheNewestAnswer() {
        var count = PendingRequestCount()
        let first = count.load()
        let second = count.load()
        count.receive([request("1"), request("2")], for: second)
        count.receive([request("1")], for: first)
        #expect(count.count == 2)
        count.set(5)
        #expect(count.count == 5)
        count.reset()
        #expect(count.count == nil)
    }
}

struct AdminReviewFixTests {
    private func user(_ name: String, roles: [Role] = [.user], enabled: Bool = true) -> AdminUser {
        AdminUser(username: name, roles: roles.map(\.rawValue), enabled: enabled)
    }

    @Test func confirmedChangesKeepEveryLoadedPage() throws {
        var list = AdminListState<AdminUser, UserFilters>(filters: UserFilters())
        let first = list.reload(UserFilters())
        list.receive(AdminPage(items: [user("a"), user("b")], total: 5), for: first)
        let moreAnswer = list.loadMore()
        let more = try #require(moreAnswer)
        list.receive(AdminPage(items: [user("c"), user("d")], total: 5), for: more)
        var changes = ConfirmedChanges<AdminUser>()
        changes.record(user("c", roles: [.user, .editor]))
        changes.record(user("x"))
        list.apply(changes.since(0))
        #expect(list.items.map(\.username) == ["a", "b", "c", "d"])
        #expect(list.items[2].has(.editor))
        #expect(list.hasMore)
        #expect(list.loadMore()?.page == 2)
        #expect(changes.since(changes.revision).isEmpty)
    }

    @Test func aChangedItemThatNoLongerMatchesLeavesTheList() {
        var list = AdminListState<AdminUser, UserFilters>(filters: UserFilters(enabled: true))
        let first = list.reload(UserFilters(enabled: true))
        list.receive(AdminPage(items: [user("a"), user("b")], total: 3), for: first)
        list.apply([user("a", enabled: false)]) { $0.enabled }
        #expect(list.items.map(\.username) == ["b"])
        #expect(list.total == 2)
    }

    @Test(arguments: [APIError.unreachable, .invalidResponse, .status(503, message: "")])
    func anUncertainFailedChangeLoadsAgain(error: APIError) {
        var state = UserDetailState(username: "nila", signedIn: "admin")
        let load = state.load()
        _ = state.receive(user("nila"), for: load)
        _ = state.request(.role(.editor, granted: true))
        let reload = state.failed(.role(.editor, granted: true), error: error)
        #expect(reload)
        // The reload shows the change was applied after all: no failure is left.
        let again = state.load()
        #expect(state.receive(user("nila", roles: [.user, .editor]), for: again) == .shown)
        #expect(state.changeError == nil)
    }

    @Test func aRefusedChangeDoesNotLoadAgain() {
        var state = UserDetailState(username: "root", signedIn: "root")
        let load = state.load()
        _ = state.receive(user("root", roles: [.admin]), for: load)
        _ = state.request(.role(.admin, granted: false))
        _ = state.confirm()
        let reload = state.failed(.role(.admin, granted: false), error: .status(409, message: "x"))
        #expect(!reload)
        let again = state.load()
        _ = state.receive(user("root", roles: [.admin]), for: again)
        #expect(state.isLastAdminError)
    }

    @Test(arguments: [APIError.unreachable, .invalidResponse])
    func anUncertainResolutionLoadsAgainAndClearsTheFailureWhenDone(error: APIError) throws {
        var state = WriterRequestsState()
        let load = state.load()
        _ = state.receive([WriterRequest(id: "1", username: "nila")], for: load)
        state.startResolution(requestId: "1", approve: true)
        let submissionAnswer = state.submitResolution()
        let submission = try #require(submissionAnswer)
        let reload = state.resolveFailed(submission, error: error)
        #expect(reload)
        let again = state.load()
        _ = state.receive([], for: again)
        #expect(state.message == nil)
        #expect(state.phase == .empty)
    }

    @Test func onlyUncertainFailuresMayHaveBeenApplied() {
        #expect(AdminRules.mayHaveApplied(.unreachable))
        #expect(AdminRules.mayHaveApplied(.invalidResponse))
        #expect(AdminRules.mayHaveApplied(.status(502, message: "")))
        #expect(!AdminRules.mayHaveApplied(.status(409, message: "")))
        #expect(!AdminRules.mayHaveApplied(.signedOut))
    }
}
