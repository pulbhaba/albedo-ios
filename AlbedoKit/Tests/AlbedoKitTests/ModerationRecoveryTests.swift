@testable import AlbedoKit
import Testing

struct ModerationReviewFixTests {
    private func novel(_ state: NovelModeration.State, reason: String? = nil) -> ModeratedNovel {
        ModeratedNovel(novel: Novel(id: "7", title: "T"), moderation: NovelModeration(state: state, reason: reason),
                       chapters: [])
    }

    private func genre(_ slug: String) -> ModerationGenre {
        ModerationGenre(slug: slug, name: slug.capitalized)
    }

    @Test(arguments: [APIError.unreachable, .invalidResponse, .status(409, message: "")])
    func anUncertainTakedownReloadsAndClosesWhenApplied(error: APIError) throws {
        var state = ModeratedNovelState(novelId: "7")
        let load = state.load()
        _ = state.receive(novel(.published), for: load)
        state.openTakedown()
        state.editReason("Copied.")
        let actionAnswer = state.confirm()
        let action = try #require(actionAnswer)
        let reload = state.failed(action, error: error)
        #expect(reload)
        #expect(state.dialog != nil)
        let again = state.load()
        _ = state.receive(novel(.takenDown, reason: "Copied."), for: again)
        #expect(state.dialog == nil)
        #expect(state.done == .takenDown)
        #expect(state.actionError == nil)
    }

    @Test func aReloadThatShowsNoChangeKeepsTheDialog() throws {
        var state = ModeratedNovelState(novelId: "7")
        let load = state.load()
        _ = state.receive(novel(.takenDown, reason: "Old"), for: load)
        state.openRestore()
        let actionAnswer = state.confirm()
        let action = try #require(actionAnswer)
        _ = state.failed(action, error: .unreachable)
        let again = state.load()
        _ = state.receive(novel(.takenDown, reason: "Old"), for: again)
        #expect(state.dialog == .restore)
        #expect(state.actionError == .unreachable)
    }

    @Test func aRefusedReasonShowsTheAppsOwnWords() throws {
        var state = ModeratedNovelState(novelId: "7")
        let load = state.load()
        _ = state.receive(novel(.published), for: load)
        state.openTakedown()
        state.editReason("Fine")
        let actionAnswer = state.confirm()
        let action = try #require(actionAnswer)
        let reload = state.failed(action, error: .status(400, message: "reason must not..."), field: "reason")
        #expect(!reload)
        guard case .takedown(let draft) = state.dialog else { Issue.record("no dialog"); return }
        #expect(draft.problem == .reasonInvisible)
        #expect(state.actionError == nil)
    }

    @Test func addingWhileTheListFailedLoadsInsteadOfShowingAPartialList() throws {
        var state = GenresState()
        let load = state.load()
        state.fail(.unreachable, for: load)
        state.editName("Poetry")
        let addAnswer = state.add()
        let add = try #require(addAnswer)
        let needsLoad = state.added(ModerationGenre(slug: add.slug, name: add.name))
        #expect(needsLoad)
        #expect(state.items.isEmpty)
        #expect(state.phase == .error(.unreachable))
        #expect(state.done == .added("Poetry"))
    }

    @Test(arguments: [APIError.unreachable, .invalidResponse, .status(500, message: "")])
    func anUncertainAddReloadsAndClearsTheFormWhenTheGenreIsThere(error: APIError) throws {
        var state = GenresState()
        let load = state.load()
        _ = state.receive([genre("fantasy")], for: load)
        state.editName("Poetry")
        let addAnswer = state.add()
        let add = try #require(addAnswer)
        let reload = state.addFailed(ModerationRequestError(error), slug: add.slug, name: add.name)
        #expect(reload)
        let again = state.load()
        _ = state.receive([genre("fantasy"), genre("poetry")], for: again)
        #expect(state.form == GenreForm())
        #expect(state.done == .added("Poetry"))
    }

    @Test func refusedFieldsUseTheAppsWords() throws {
        var state = GenresState()
        let load = state.load()
        _ = state.receive([], for: load)
        state.editName("Poetry")
        let addAnswer = state.add()
        let add = try #require(addAnswer)
        state.addFailed(ModerationRequestError(.status(400, message: "slug ..."), field: "slug"), slug: add.slug,
                        name: add.name)
        #expect(state.form.slugError == .rule(.slugFormat))
    }

    @Test(arguments: [APIError.unreachable, .invalidResponse, .status(502, message: "")])
    func anUncertainChangeReloads(error: APIError) throws {
        var state = GenresState()
        let load = state.load()
        _ = state.receive([genre("poetry")], for: load)
        let changeAnswer = state.setRetired("poetry", retired: true)
        let change = try #require(changeAnswer)
        let reload = state.changeFailed(change, error: ModerationRequestError(error))
        #expect(reload)
    }

    @Test func whitespaceMatchesTheService() {
        // U+3000 ideographic space, U+00A0 no-break space, U+2028 line separator, U+001F unit separator.
        #expect(ModerationRules.genreName("\u{3000}Slice\u{00A0}of\u{2028}Life\u{001F}") == "Slice of Life")
        #expect(ModerationRules.nameProblem("a\u{001F}b") == nil)
        #expect(AdminRules.trimmed("\u{001F}\u{3000} Reason \u{00A0}\u{2028}") == "Reason")
        #expect(ModerationRules.reasonProblem("\u{001F}Reason\u{001F}") == nil)
        #expect(ModerationRules.reasonProblem("Rea\u{001F}son") == .reasonInvisible)
        #expect(AdminRules.trimmed("\u{200B}x") == "\u{200B}x")
    }
}
