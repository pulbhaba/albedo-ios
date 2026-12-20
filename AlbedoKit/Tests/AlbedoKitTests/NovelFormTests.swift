@testable import AlbedoKit
import Foundation
import Testing

struct ManuscriptModelTests {
    @Test func decodesTheAuthorView() throws {
        let novel = try JSONDecoder().decode(Manuscript.self, from: Data(manuscriptJSON.utf8))
        #expect(novel.id == "n1")
        #expect(!novel.isPublished)
        #expect(novel.synopsis.isEmpty)
        #expect(novel.isbn == "030640615X")
        #expect(novel.draftChapterCount == 2)
        #expect(!novel.isTakenDown)
    }

    @Test func readsATakedown() throws {
        let json = #"{"id":7,"title":"T","status":"published","moderation":{"state":"taken_down","#
            + #""reason":" Copied text. ","at":"2026-12-19T10:00:00+00:00","by":"admin"}}"#
        let novel = try JSONDecoder().decode(Manuscript.self, from: Data(json.utf8))
        #expect(novel.id == "7")
        #expect(novel.isTakenDown)
        #expect(novel.moderation?.reason == "Copied text.")
        #expect(!novel.isCoverPublic)
    }

    @Test func requiresIdAndTitle() {
        let data = Data(#"{"id":"n1"}"#.utf8)
        #expect(throws: (any Error).self) { try JSONDecoder().decode(Manuscript.self, from: data) }
    }

    @Test func chapterStatesAndPublishActions() throws {
        let decode = { (json: String) in try JSONDecoder().decode(ManuscriptChapter.self, from: Data(json.utf8)) }
        let draft = try decode(chapterJSON("a", order: 1))
        let published = try decode(chapterJSON("b", order: 2, status: "published"))
        let changed = try decode(chapterJSON("c", order: 3, status: "published", changes: true))
        #expect(draft.state == .draft && draft.publishAction == .publish)
        #expect(published.state == .published && published.publishAction == nil)
        #expect(changed.state == .changesNotPublished && changed.publishAction == .publishChanges)
        #expect(throws: (any Error).self) { try decode(chapterJSON("d", order: 4, status: "archived")) }
    }

    @Test func countsWordsLikeTheService() {
        #expect(WordCount.count("") == 0)
        #expect(WordCount.count("  one two\nthree  ") == 3)
        #expect(WordCount.count("මම ගෙදර යනවා") == 3)
        #expect(WordCount.count("日本語 text") == 4)
    }

    @Test func movesAndChecksPermutations() {
        #expect(ChapterOrder.move(["a", "b", "c"], from: 0, to: 2) == ["b", "c", "a"])
        #expect(ChapterOrder.move(["a", "b"], from: 0, to: 5) == ["a", "b"])
        #expect(ChapterOrder.isPermutation(["b", "a"], of: ["a", "b"]))
        #expect(!ChapterOrder.isPermutation(["a", "a"], of: ["a", "b"]))
        #expect(!ChapterOrder.isPermutation(["a"], of: ["a", "b"]))
    }
}

struct NovelFormTests {
    @Test func validatesLikeTheService() {
        var form = NovelForm(title: "  ")
        #expect(form.validate()[.title] == .titleRequired)
        form.title = String(repeating: "x", count: 256)
        form.synopsis = String(repeating: "s", count: 5001)
        form.coverUrl = "ftp://example.com/c.jpg"
        form.genres = ["a", "b", "c", "d"]
        form.tags = [String(repeating: "t", count: 31)]
        form.isbn = String(repeating: "1", count: 33)
        let errors = form.validate()
        #expect(errors[.title] == .tooLong(max: 255))
        #expect(errors[.synopsis] == .tooLong(max: 5000))
        #expect(errors[.coverUrl] == .invalidURL)
        #expect(errors[.genres] == .tooManyGenres(max: 3))
        #expect(errors[.tags] == .tagTooLong(max: 30))
        #expect(errors[.isbn] == .tooLong(max: 32))
        #expect(NovelForm(title: "T", synopsis: String(repeating: "ස", count: 5000)).validate().isEmpty)
    }

    @Test func limitsGenresAndTags() {
        var form = NovelForm(title: "T")
        for slug in ["a", "b", "c", "d"] { form.toggleGenre(slug) }
        #expect(form.genres == ["a", "b", "c"])
        form.toggleGenre("b")
        #expect(form.genres == ["a", "c"])
        form.addTags(" Slow  burn , slow burn,, magic ")
        #expect(form.tags == ["Slow burn", "magic"])
        form.addTags((1...12).map { "t\($0)" }.joined(separator: ","))
        #expect(form.tags.count == 10)
    }

    @Test func createBodyLeavesOutEmptyValues() {
        let form = NovelForm(title: " T ", synopsis: " S ", coverUrl: "", tags: [" a  b "], isbn: " ")
        #expect(form.createBody() == [
            "title": .string("T"), "synopsis": .string("S"), "genres": .strings([]),
            "tags": .strings(["a b"]), "completionStatus": .string("ongoing")
        ])
    }

    @Test func updateBodySendsOnlyChangesAndNullClears() {
        let original = NovelForm(title: "T", synopsis: "S", coverUrl: "https://x.test/c.jpg", genres: ["a"],
                                 tags: ["t"], completionStatus: .ongoing, isbn: "123")
        var form = original
        #expect(form.updateBody(from: original).isEmpty)
        #expect(!form.hasChanges(from: original))
        form.synopsis = "  "
        form.coverUrl = ""
        form.isbn = ""
        form.completionStatus = .hiatus
        form.genres = ["a", "b"]
        #expect(form.updateBody(from: original) == [
            "synopsis": .null, "coverUrl": .null, "isbn": .null,
            "completionStatus": .string("hiatus"), "genres": .strings(["a", "b"])
        ])
    }

    @Test func mapsServiceFailuresToFields() {
        let field = NovelFormFailure(ManuscriptRequestError(.status(400, message: "Bad ISBN."), field: "isbn"))
        #expect(field == .field(.isbn, .server("Bad ISBN.")))
        let taken = NovelFormFailure(ManuscriptRequestError(.status(409, message: "ISBN in use")))
        #expect(taken == .field(.isbn, .isbnTaken))
        let unknown = NovelFormFailure(ManuscriptRequestError(.status(400, message: "Bad body."), field: "body"))
        #expect(unknown == .general(.server(status: 400, message: "Bad body.")))
        #expect(NovelFormFailure(ManuscriptRequestError(.unreachable)) == .general(.unreachable))
    }

    @Test func deletionNeedsTheExactTitle() {
        #expect(NovelDeletion.isConfirmed(typed: " The Road ", title: "The Road"))
        #expect(!NovelDeletion.isConfirmed(typed: "the road", title: "The Road"))
        #expect(!NovelDeletion.isConfirmed(typed: "", title: " "))
    }
}

struct NovelFormStateTests {
    private let novel = Manuscript(id: "n1", title: "T", synopsis: "S", isbn: "123")

    @Test func submitsNothingWithoutChangesOrWithErrors() {
        var state = NovelFormState(novel)
        #expect(!state.canSubmit)
        let result1 = state.submit()
        #expect(result1 == nil)
        state.form.title = ""
        let result2 = state.submit()
        #expect(result2 == nil)
        #expect(state.errors[.title] == .titleRequired)
        state.edited(.title)
        #expect(state.errors[.title] == nil)
    }

    @Test func savesAndShowsServerErrorsUnderTheField() {
        var state = NovelFormState(novel)
        state.form.isbn = "999"
        let result3 = state.submit()
        #expect(result3 == ["isbn": .string("999")])
        #expect(state.isSaving)
        let result4 = state.submit()
        #expect(result4 == nil)
        state.failed(.field(.isbn, .isbnTaken))
        #expect(!state.isSaving)
        #expect(state.errors[.isbn] == .isbnTaken)
        #expect(state.form.isbn == "999")
        _ = state.submit()
        state.saved(Manuscript(id: "n1", title: "T", synopsis: "S", isbn: "999"))
        #expect(state.didSave && !state.hasChanges)
    }

    @Test func aReloadKeepsEdits() {
        var state = NovelFormState(novel)
        state.form.title = "Mine"
        state.adopt(Manuscript(id: "n1", title: "T", synopsis: "Changed elsewhere", isbn: "123"))
        #expect(state.form.title == "Mine")
        #expect(state.form.synopsis == "S")
        var untouched = NovelFormState(novel)
        untouched.adopt(Manuscript(id: "n1", title: "New", synopsis: "S"))
        #expect(untouched.form.title == "New")
    }

    @Test func aTypedTagCountsAsAChangeAndIsSaved() {
        var state = NovelFormState(novel)
        state.tagInput = "  slow  burn "
        #expect(state.hasChanges && state.canSubmit)
        let body = state.submit()
        #expect(body == ["tags": .strings(["slow burn"])])
        #expect(state.tagInput.isEmpty)
        state.reset()
        #expect(!state.hasChanges)
    }

    @Test func editsTypedDuringASaveSurviveItsAnswer() {
        var state = NovelFormState(novel)
        state.form.title = "Sent title"
        _ = state.submit()
        // While the save runs the writer keeps typing in another field.
        state.form.synopsis = "Typed during the save"
        state.saved(Manuscript(id: "n1", title: "Sent title", synopsis: "S", isbn: "123"))
        #expect(state.form.title == "Sent title")
        #expect(state.form.synopsis == "Typed during the save")
        #expect(state.hasChanges)
        #expect(state.form.updateBody(from: state.original) == ["synopsis": .string("Typed during the save")])
    }

    @Test func aNewNovelAlwaysSubmitsTheCreateBody() {
        var state = NovelFormState()
        state.form.title = "First"
        let result5 = state.submit()
        #expect(result5?["title"] == .string("First"))
        state.cancelled()
        #expect(!state.isSaving && state.generalError == nil)
    }
}
