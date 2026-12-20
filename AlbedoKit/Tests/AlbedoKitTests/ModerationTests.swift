@testable import AlbedoKit
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing

func makeModerationService(_ handler: @escaping StubTransport.Handler) -> (ModerationService, StubTransport) {
    let transport = StubTransport(handler)
    let store = InMemoryTokenStore(StoredTokens(
        accessToken: makeAccessToken(sub: "admin", roles: ["ROLE_ADMIN"]),
        refreshToken: "refresh",
        expiresAt: Date().addingTimeInterval(3600)
    ))
    let sessions = SessionManager(configuration: testConfiguration, transport: transport, store: store)
    return (ModerationService(configuration: testConfiguration, session: sessions), transport)
}

func moderatedNovelJSON(_ id: Int = 7, state: String = "published", chapters: Bool = false) -> String {
    let reason = state == "taken_down" ? #""Copied text.""# : "null"
    let list = chapters
        ? #","chapters":[{"number":1,"chapterId":11,"title":"One","publishedAt":"2026-12-01T10:00:00+00:00","#
            + #""lastPublishedAt":null}]"#
        : ""
    return #"{"id":\#(id),"title":"The River Road","authorId":"42","authorName":"Night Owl","status":"published","#
        + #""synopsis":null,"genres":["fantasy"],"tags":[],"completionStatus":"ongoing","publishedChapterCount":1,"#
        + #""favoriteCount":3,"isbn":null,"updatedAt":"2026-12-19T10:00:00+00:00","#
        + #""moderation":{"state":"\#(state)","reason":\#(reason),"at":null,"by":"admin"}\#(list)}"#
}

private func genre(_ slug: String, retired: Bool = false, novels: Int = 0) -> ModerationGenre {
    ModerationGenre(slug: slug, name: slug.capitalized, retired: retired, novelCount: novels)
}

struct ModerationServiceTests {
    @Test func listsNovelsWithFiltersAsAnOffset() async throws {
        let (service, transport) = makeModerationService { _ in
            response(200, #"{"items":[\#(moderatedNovelJSON())],"total":30,"limit":20,"offset":20}"#)
        }
        let page = try await service.novels(NovelFilters(query: " owl ", state: .takenDown), page: 1)
        #expect(page.items.first?.id == "7")
        #expect(page.items.first?.author == "Night Owl")
        #expect(page.total == 30)
        #expect(transport.requests.first?.url?.query == "q=owl&state=taken_down&limit=20&offset=20")
    }

    @Test(arguments: [(204, ""), (200, #"{"items":[],"total":0}"#)])
    func onlyNoContentOrAnExplicitEmptyPageIsEmpty(status: Int, body: String) async throws {
        let (service, _) = makeModerationService { _ in response(status, body) }
        #expect(try await service.novels(NovelFilters(), page: 0).items.isEmpty)
        #expect(try await service.genres().isEmpty)
    }

    @Test(arguments: ["", "null", "[]", "{}", #"{"items":[{"id":1,"title":"No moderation"}]}"#])
    func anUnreadableListIsAnError(body: String) async throws {
        let (service, _) = makeModerationService { _ in response(200, body) }
        await #expect(throws: ModerationRequestError(.invalidResponse)) {
            try await service.novels(NovelFilters(), page: 0)
        }
    }

    @Test func theDetailNeedsItsChapters() async throws {
        let (service, _) = makeModerationService { request in
            response(200, moderatedNovelJSON(chapters: request.url?.path == "/moderation/novels/7"))
        }
        let novel = try await service.novel("7")
        #expect(novel.chapters?.map(\.chapterId) == ["11"])
        await #expect(throws: ModerationRequestError(.invalidResponse)) { try await service.novel("8") }
    }

    @Test func takesDownWithATrimmedReasonAndRestores() async throws {
        let (service, transport) = makeModerationService { request in
            response(200, moderatedNovelJSON(state: request.url?.path.hasSuffix("takedown") == true
                ? "taken_down" : "published"))
        }
        let down = try await service.takedown(novelId: "7", reason: "  Copied text.\n")
        #expect(down.isTakenDown)
        #expect(down.moderation.reason == "Copied text.")
        let restored = try await service.restore(novelId: "7")
        #expect(!restored.isTakenDown)
        #expect(bodyText(transport.requests[0]) == #"{"reason":"Copied text."}"#)
        #expect(transport.requests.map { $0.url?.path ?? "" } == [
            "/moderation/novels/7/takedown", "/moderation/novels/7/restore"
        ])
    }

    @Test func aRefusedReasonNamesItsField() async throws {
        let (service, _) = makeModerationService { _ in
            response(400, #"{"error":"validation_error","message":"Reason is required.","field":"reason"}"#)
        }
        await #expect(throws: ModerationRequestError(.status(400, message: "Reason is required."), field: "reason")) {
            try await service.takedown(novelId: "7", reason: "x")
        }
    }

    @Test func createsAndUpdatesGenresWithOnlyTheGivenFields() async throws {
        let (service, transport) = makeModerationService { request in
            request.httpMethod == "POST"
                ? response(201, #"{"slug":"slice-of-life","name":"Slice of Life","retired":false,"novelCount":0}"#)
                : response(200, #"{"slug":"horror","name":"Horror","retired":true,"novelCount":4}"#)
        }
        let created = try await service.createGenre(slug: "slice-of-life", name: "Slice of Life")
        #expect(created.slug == "slice-of-life")
        let retired = try await service.updateGenre(slug: "horror", retired: true)
        #expect(retired.retired)
        _ = try await service.updateGenre(slug: "horror", name: "Horror")
        #expect(bodyText(transport.requests[0]) == #"{"name":"Slice of Life","slug":"slice-of-life"}"#)
        #expect(bodyText(transport.requests[1]) == #"{"retired":true}"#)
        #expect(bodyText(transport.requests[2]) == #"{"name":"Horror"}"#)
        #expect(transport.requests[1].httpMethod == "PATCH")
    }
}

struct ModerationRulesTests {
    @Test func takedownReasonsAreTrimmedAndLimited() {
        #expect(ModerationRules.reasonProblem("   ") == .reasonRequired)
        #expect(ModerationRules.reasonProblem(String(repeating: "අ", count: 500)) == nil)
        #expect(ModerationRules.reasonProblem(String(repeating: "x", count: 501)) == .reasonTooLong)
        #expect(ModerationRules.reasonProblem("Line one\n\tLine two") == nil)
        #expect(ModerationRules.reasonProblem("Hidden\u{200B}text") == .reasonInvisible)
        #expect(ModerationRules.reasonProblem("Bell\u{07}") == .reasonInvisible)
        #expect(ModerationRules.reasonProblem("Para\u{2029}graph") == .reasonInvisible)
        #expect(ModerationRules.reasonProblem("Copied from ශ්\u{200D}රී Lanka") == nil)
    }

    @Test func joinersFollowTheServiceRule() {
        // After a virama (Sinhala conjuncts), or between two visible characters (emoji sequences).
        #expect(ModerationRules.nameProblem("ශ්\u{200D}රී") == nil)
        #expect(ModerationRules.nameProblem("ශ්\u{200C}\u{200D}රී") == nil)
        #expect(ModerationRules.nameProblem("👩\u{200D}🚀 stories") == nil)
        // First, last, next to whitespace or another hidden character.
        #expect(ModerationRules.nameProblem("\u{200D}Fantasy") == .nameInvisible)
        #expect(ModerationRules.nameProblem("Fantasy\u{200D}") == .nameInvisible)
        #expect(ModerationRules.nameProblem("Dark \u{200D}Fantasy") == .nameInvisible)
        #expect(ModerationRules.nameProblem("Da\u{200D}\u{200B}rk") == .nameInvisible)
        #expect(ModerationRules.nameProblem("Da\u{200B}rk") == .nameInvisible)
        #expect(ModerationRules.nameProblem("Da\u{202E}rk") == .nameInvisible)
    }

    @Test func slugsAreLowerCaseWordsWithSingleHyphens() {
        #expect(ModerationRules.slugProblem("slice-of-life") == nil)
        #expect(ModerationRules.slugProblem("sci-fi-2") == nil)
        #expect(ModerationRules.slugProblem(" ") == .slugRequired)
        #expect(ModerationRules.slugProblem("Slice") == .slugFormat)
        #expect(ModerationRules.slugProblem("double--hyphen") == .slugFormat)
        #expect(ModerationRules.slugProblem("-lead") == .slugFormat)
        #expect(ModerationRules.slugProblem("trail-") == .slugFormat)
        #expect(ModerationRules.slugProblem("with space") == .slugFormat)
        #expect(ModerationRules.slugProblem(String(repeating: "a", count: 41)) == .slugTooLong)
    }

    @Test func namesCollapseWhitespaceAndRefuseInvisibleCharacters() {
        #expect(ModerationRules.genreName("  Slice \n of   Life ") == "Slice of Life")
        #expect(ModerationRules.nameProblem(" ") == .nameRequired)
        #expect(ModerationRules.nameProblem(String(repeating: "x", count: 61)) == .nameTooLong)
        #expect(ModerationRules.nameProblem("ප්\u{0DBB}බන්ධ කතා") == nil)
    }

    @Test func suggestsSlugsLikeTheWebApp() {
        #expect(ModerationRules.suggestSlug("Slice of Life") == "slice-of-life")
        #expect(ModerationRules.suggestSlug("  Café  Noir! ") == "cafe-noir")
        #expect(ModerationRules.suggestSlug("ශ්‍රී Lanka 2") == "lanka-2")
        #expect(ModerationRules.suggestSlug(String(repeating: "ab ", count: 20)).count <= 40)
        #expect(!ModerationRules.suggestSlug(String(repeating: "ab ", count: 20)).hasSuffix("-"))
    }
}

struct ModeratedNovelStateTests {
    private func novel(_ state: NovelModeration.State, reason: String? = nil, chapters: Bool = true) -> ModeratedNovel {
        ModeratedNovel(
            novel: Novel(id: "7", title: "The River Road"),
            moderation: NovelModeration(state: state, reason: reason),
            chapters: chapters ? [ModeratedChapter(chapterId: "11", number: 1, title: "One")] : nil
        )
    }

    private func loaded(_ shown: ModeratedNovel) -> ModeratedNovelState {
        var state = ModeratedNovelState(novelId: "7")
        let request = state.load()
        _ = state.receive(shown, for: request)
        return state
    }

    @Test func takingDownNeedsAValidReasonAndKeepsTheChapters() throws {
        var state = loaded(novel(.published))
        state.openTakedown()
        #expect(state.confirm() == nil)
        guard case .takedown(let draft) = state.dialog else { Issue.record("no dialog"); return }
        #expect(draft.problem == .reasonRequired)
        state.editReason("  Copied text. ")
        let actionAnswer = state.confirm()
        let action = try #require(actionAnswer)
        #expect(action == .takedown(reason: "Copied text."))
        #expect(state.confirm() == nil)
        state.dismissDialog()
        #expect(state.dialog != nil)
        state.succeeded(action, answer: novel(.takenDown, reason: "Copied text.", chapters: false))
        #expect(state.novel?.isTakenDown == true)
        #expect(state.novel?.chapters?.count == 1)
        #expect(state.done == .takenDown)
        #expect(state.dialog == nil)
    }

    @Test func aTakenDownNovelChangesItsReasonOrIsRestored() throws {
        var state = loaded(novel(.takenDown, reason: "Old"))
        state.openTakedown()
        #expect(state.dialog == .takedown(TakedownDraft(reason: "Old", changing: true)))
        state.dismissDialog()
        state.openRestore()
        let restoreAnswer = state.confirm()
        let restore = try #require(restoreAnswer)
        state.succeeded(restore, answer: novel(.published, chapters: false))
        #expect(state.done == .restored)
        state.openRestore()
        #expect(state.dialog == nil)
    }

    @Test func aRefusedActionKeepsTheDialogAndTheNovel() throws {
        var state = loaded(novel(.published))
        state.openTakedown()
        state.editReason("Reason")
        let actionAnswer = state.confirm()
        let action = try #require(actionAnswer)
        let reload1 = state.failed(action, error: .status(400, message: "x"))
        #expect(!reload1)
        #expect(state.actionError == .server(status: 400, message: "x"))
        #expect(state.dialog != nil)
        #expect(state.novel?.isTakenDown == false)
        let again = state.confirm()
        #expect(again != nil)
        let reload2 = state.failed(action, error: .status(404, message: ""))
        #expect(reload2)
    }

    @Test func aLoadThatOverlappedAnActionIsSentAgain() throws {
        var state = loaded(novel(.published))
        let load = state.load()
        state.openTakedown()
        state.editReason("Reason")
        let actionAnswer = state.confirm()
        let action = try #require(actionAnswer)
        state.succeeded(action, answer: novel(.takenDown, reason: "Reason"))
        #expect(state.receive(novel(.published), for: load) == .loadAgain)
        #expect(state.novel?.isTakenDown == true)
    }

    @Test func openingAnotherChapterDropsTheOldAnswer() {
        var state = ModeratedChapterState(chapterId: "1")
        let first = state.open()
        let second = state.open("2")
        let content = ChapterContent(novelTitle: "N", chapterId: "1", title: "One", number: 1,
                                     totalPublishedChapters: 2, previousChapterId: nil, nextChapterId: "2", body: "x")
        state.receive(content, for: first)
        #expect(state.phase == .loading)
        state.fail(.status(404, message: ""), for: second)
        #expect(state.phase == .error(.notFound))
    }
}

struct GenresStateTests {
    private func loaded(_ items: [ModerationGenre]) -> GenresState {
        var state = GenresState()
        let request = state.load()
        _ = state.receive(items, for: request)
        return state
    }

    @Test func addingChecksTheFieldsAndShowsATakenSlug() throws {
        var state = loaded([genre("fantasy")])
        #expect(state.add() == nil)
        #expect(state.form.nameError == .rule(.nameRequired))
        state.editName("Slice of Life")
        #expect(state.form.slug == "slice-of-life")
        #expect(state.form.nameError == nil)
        let sentAnswer = state.add()
        let sent = try #require(sentAnswer)
        #expect(sent.slug == "slice-of-life" && sent.name == "Slice of Life")
        #expect(state.add() == nil)
        let reloadAfter409 = state.addFailed(
            ModerationRequestError(.status(409, message: "Exists")), slug: sent.slug, name: sent.name
        )
        #expect(!reloadAfter409)
        #expect(state.form.slugError == .slugTaken("slice-of-life"))
        #expect(state.items.count == 1)
        state.editSlug("slice-of-life-2")
        let retryAnswer = state.add()
        let retry = try #require(retryAnswer)
        state.added(ModerationGenre(slug: retry.slug, name: retry.name))
        #expect(state.items.map(\.slug) == ["fantasy", "slice-of-life-2"])
        #expect(state.form == GenreForm())
        #expect(state.done == .added("Slice of Life"))
    }

    @Test func anEditedSlugNoLongerFollowsTheName() {
        var state = loaded([])
        state.editSlug("my-slug")
        state.editName("Other Name")
        #expect(state.form.slug == "my-slug")
    }

    @Test func retiringAUsedGenreAsksFirstButBringingBackDoesNot() throws {
        var state = loaded([genre("horror", novels: 4), genre("poetry"), genre("old", retired: true)])
        #expect(state.setRetired("horror", retired: true) == nil)
        #expect(state.confirmingRetire?.slug == "horror")
        let confirmedAnswer = state.confirmRetire()
        let confirmed = try #require(confirmedAnswer)
        #expect(confirmed == GenreChange(slug: "horror", name: nil, retired: true))
        #expect(state.setRetired("horror", retired: true) == nil)
        #expect(state.confirmingRetire == nil)
        #expect(state.setRetired("poetry", retired: true) != nil)
        #expect(state.setRetired("old", retired: false) != nil)
        state.changed(confirmed, genre: genre("horror", retired: true, novels: 4))
        #expect(state.items.first?.retired == true)
        #expect(state.done == .retired("Horror"))
    }

    @Test func aRefusedChangeStaysOnItsRowAndAMissingGenreReloads() throws {
        var state = loaded([genre("poetry")])
        let changeAnswer = state.setRetired("poetry", retired: true)
        let change = try #require(changeAnswer)
        let reload3 = state.changeFailed(change, error: ModerationRequestError(.status(400, message: "x")))
        #expect(!reload3)
        #expect(state.rowError == GenreRowError(slug: "poetry", error: .server(status: 400, message: "x")))
        #expect(state.items.first?.retired == false)
        let againAnswer = state.setRetired("poetry", retired: true)
        let again = try #require(againAnswer)
        let reload4 = state.changeFailed(again, error: ModerationRequestError(.status(404, message: "")))
        #expect(reload4)
    }

    @Test func renamingValidatesAndSkipsAnUnchangedName() throws {
        var state = loaded([genre("poetry")])
        state.startRename("poetry")
        state.editRename("  ")
        #expect(state.saveRename() == nil)
        #expect(state.renaming?.error == .rule(.nameRequired))
        state.editRename("Poetry")
        #expect(state.saveRename() == nil)
        #expect(state.renaming == nil)
        state.startRename("poetry")
        state.editRename("Verse  and   Poetry")
        let renameAnswer = state.saveRename()
        let rename = try #require(renameAnswer)
        #expect(rename.name == "Verse and Poetry")
        _ = state.changeFailed(rename, error: ModerationRequestError(.status(400, message: "Too long."), field: "name"))
        // The service's English text is not shown; the app names the problem itself.
        #expect(state.renaming?.error == .rule(.nameInvisible))
        let retryAnswer = state.saveRename()
        let retry = try #require(retryAnswer)
        state.changed(retry, genre: ModerationGenre(slug: "poetry", name: "Verse and Poetry"))
        #expect(state.renaming == nil)
        #expect(state.done == .renamed("Verse and Poetry"))
    }

    @Test func anOverlappingLoadIsSentAgain() throws {
        var state = loaded([genre("poetry")])
        let load = state.load()
        let changeAnswer = state.setRetired("poetry", retired: true)
        let change = try #require(changeAnswer)
        state.changed(change, genre: genre("poetry", retired: true))
        #expect(state.receive([genre("poetry")], for: load) == .loadAgain)
    }
}
