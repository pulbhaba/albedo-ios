import AlbedoKit
import Observation
import SwiftUI

/// The chapter editor's state. Saving rules live in `ChapterSaver`; this
/// loads the chapter, mirrors the text and the save status for the view,
/// and runs publish and unpublish.
@MainActor
@Observable
final class ChapterEditorModel {
    enum Phase: Equatable {
        case loading
        case failed(ContentError)
        case ready
    }

    struct Message: Equatable {
        let tone: NoticeView.Tone
        let text: String
    }

    let novelId: String
    let chapterId: String
    private(set) var phase = Phase.loading
    /// The editor's text; changes go through `setTitle` and `setBody`.
    private(set) var title = ""
    private(set) var body = ""
    private(set) var autosave = AutosaveState()
    /// The chapter as the service last described it (status, pending changes).
    private(set) var chapter: ManuscriptChapter?
    private(set) var novel: Manuscript?
    /// Position among all chapters, and their count.
    private(set) var position: (number: Int, total: Int)?
    /// Unsaved text from an earlier session, offered for restoring.
    private(set) var offeredCopy: LocalDraft?
    /// Stored copies that could not be opened (kept; Try again reads them again).
    private(set) var unreadableCopies = 0
    /// The service refused the title; body saves go on without it.
    private(set) var isTitleRefused = false
    /// Words in the body, counted shortly after typing stops, off the main actor.
    private(set) var wordCount = 0
    /// The service's version while a conflict is shown.
    private(set) var conflictVersion: ChapterDraft?
    var showsConflict = false
    private(set) var message: Message?
    private(set) var isBusy = false
    /// A publish or unpublish waiting for the writer's confirmation.
    var pendingAction: ChapterAction?

    private let service: ManuscriptsService?
    private let username: String
    private let store: (any DraftStore)?
    private var saver: ChapterSaver?
    private var wordCountTask: Task<Void, Never>?

    init(novelId: String, chapterId: String, service: ManuscriptsService?, username: String,
         store: (any DraftStore)? = FileDraftStore.standard()) {
        self.novelId = novelId
        self.chapterId = chapterId
        self.service = service
        self.username = username
        self.store = store
    }

    var isTakenDown: Bool { novel?.isTakenDown ?? false }
    var titleIsBlank: Bool { title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    // MARK: Loading

    func load() async {
        guard let service, saver == nil else { return }
        phase = .loading
        do throws(ManuscriptRequestError) {
            let draft = try await service.draft(novelId: novelId, chapterId: chapterId)
            guard !Task.isCancelled, saver == nil else { return }
            start(with: draft)
        } catch {
            guard !Task.isCancelled else { return }
            if error.error.statusCode == 404 {
                // The chapter is gone: its local copies have nothing to go back to.
                store?.removeCopies(for: DraftKey(username: username, novelId: novelId, chapterId: chapterId))
            }
            phase = .failed(ContentError(error.error))
            return
        }
        await refreshContext()
    }

    private func start(with draft: ChapterDraft) {
        let key = DraftKey(username: username, novelId: novelId, chapterId: chapterId)
        let service = service
        let novelId = novelId
        let chapterId = chapterId
        let username = username
        let saver = ChapterSaver(draft: draft, key: key, store: store) { input in
            // Never send one account's text with another account's session:
            // the text stays in this account's local copy instead.
            guard let service, await service.currentUsername() == username else {
                throw ManuscriptRequestError(.signedOut)
            }
            return try await service.save(novelId: novelId, chapterId: chapterId, input)
        }
        saver.onState = { [weak self, weak saver] state in
            self?.autosave = state
            self?.isTitleRefused = saver?.isTitleRefused ?? false
        }
        saver.onSaved = { [weak self] in self?.chapter = $0.chapter }
        saver.onConflict = { [weak self] in self?.conflictFound() }
        self.saver = saver
        chapter = draft.chapter
        title = draft.title
        body = draft.body
        show(saver.takeOfferedCopy())
        countWords()
        phase = .ready
    }

    /// The novel (takedown, Published) and the chapter's position. Failures
    /// leave the editor usable.
    private func refreshContext() async {
        guard let service else { return }
        if let novel = try? await service.manuscript(novelId) { self.novel = novel }
        if let chapters = try? await service.chapters(novelId: novelId),
           let index = chapters.firstIndex(where: { $0.chapterId == chapterId }) {
            position = (index + 1, chapters.count)
        }
    }

    // MARK: Editing

    func setTitle(_ value: String) {
        title = ChapterSaver.limitedTitle(value)
        saver?.edit(EditorText(title: title, body: body))
        isTitleRefused = saver?.isTitleRefused ?? false
    }

    func setBody(_ value: String) {
        body = value
        saver?.edit(EditorText(title: title, body: body))
        countWords()
    }

    /// Counts words 0.3 s after typing stops, away from the main actor.
    private func countWords() {
        wordCountTask?.cancel()
        let text = body
        wordCountTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
            let count = await Task.detached(priority: .utility) { WordCount.count(text) }.value
            guard !Task.isCancelled else { return }
            self?.wordCount = count
        }
    }

    private func show(_ offer: CopyOffer) {
        offeredCopy = offer.copy
        unreadableCopies = offer.unreadable
    }

    /// The title saves when the writer leaves its field (readers see it at once).
    func titleFocusChanged(_ focused: Bool) {
        saver?.titleReady = !focused
        if !focused, saver?.titlePending == true {
            Task { await saver?.flush() }
        }
    }

    func saveNow() {
        Task { await saver?.flush() }
    }

    /// Puts the copy back; its first save is checked against the version it
    /// was based on, so newer text saved elsewhere opens the conflict sheet.
    func restoreOfferedCopy() {
        guard let copy = offeredCopy, let saver else { return }
        saver.restore(copy)
        title = saver.text.title
        body = saver.text.body
        countWords()
        // The restored text is the copy written while typing from now on.
        saver.persistLocal()
        show(saver.settleOfferedCopy())
    }

    func discardOfferedCopy() {
        guard let saver else { return }
        show(saver.settleOfferedCopy())
    }

    /// Reads the copies that could not be opened again.
    func retryUnreadableCopies() {
        guard let saver else { return }
        let offer = saver.takeOfferedCopy(includingTyping: false)
        show(offer)
    }

    // MARK: Conflict

    private func conflictFound() {
        showsConflict = true
        conflictVersion = nil
        Task {
            conflictVersion = try? await service?.draft(novelId: novelId, chapterId: chapterId)
        }
    }

    /// "Load the saved version": the writer's text stays on the device as an offered copy.
    func loadSavedVersion() {
        guard let service, let saver else { return }
        showsConflict = false
        Task {
            do throws(ManuscriptRequestError) {
                let draft: ChapterDraft
                if let known = conflictVersion {
                    draft = known
                } else {
                    draft = try await service.draft(novelId: novelId, chapterId: chapterId)
                }
                let kept = saver.offerCurrentText()
                saver.reset(draft)
                chapter = draft.chapter
                title = draft.title
                body = draft.body
                countWords()
                if let kept { offeredCopy = kept }
            } catch {
                message = Message(tone: .error, text: String(localized: "Could not load the saved version.")
                    + " " + ContentError(error.error).writerMessage)
            }
        }
    }

    /// "Keep my text": saves again without the conflict check.
    func keepMyText() {
        showsConflict = false
        Task { await saver?.overwrite() }
    }

    // MARK: Leaving

    /// Saves what is pending; `true` when nothing would be lost by leaving.
    func prepareToLeave() async -> Bool {
        guard let saver else { return true }
        if saver.isClean { return true }
        return await saver.flush()
    }

    /// The app is going to the background: keep a copy and try to save.
    func backgrounded() {
        saver?.persistLocal()
        saveNow()
    }
}

extension ChapterEditorModel {
    // MARK: Publishing

    /// Saves first; asks for confirmation only once the text is on the service.
    func request(_ action: ChapterAction) {
        guard let saver, !isBusy else { return }
        if action != .unpublish, isTakenDown { return }
        isBusy = true
        message = nil
        Task {
            defer { isBusy = false }
            if await saver.flush() {
                pendingAction = action
            } else {
                message = Message(tone: .error, text: String(localized: """
                    Save the chapter before publishing it. Check the save status and try again.
                    """))
            }
        }
    }

    func confirm(_ action: ChapterAction) {
        guard let service, let saver, !isBusy else { return }
        isBusy = true
        message = nil
        let novelId = novelId
        let chapterId = chapterId
        Task {
            defer { isBusy = false }
            do {
                let updated = try await saver.runAction(
                    requireSaved: action != .unpublish,
                    updatedAt: { $0.updatedAt },
                    action: {
                        action == .unpublish
                            ? try await service.unpublish(novelId: novelId, chapterId: chapterId)
                            : try await service.publish(novelId: novelId, chapterId: chapterId)
                    }
                )
                chapter = updated
                message = Message(tone: .success, text: action == .unpublish
                    ? String(localized: "Unpublished. Readers can no longer open this chapter.")
                    : String(localized: "Published. Readers see this text now."))
            } catch is UnsavedChangesError {
                message = Message(tone: .error, text: String(localized: """
                    Save the chapter before publishing it. Check the save status and try again.
                    """))
            } catch {
                let failure = (error as? ManuscriptRequestError) ?? ManuscriptRequestError(.unreachable)
                message = Message(tone: .error, text: Self.failureText(action, ChapterActionFailure(action, failure)))
            }
            await refreshContext()
        }
    }

    private static func failureText(_ action: ChapterAction, _ failure: ChapterActionFailure) -> String {
        switch failure {
        case .takenDown:
            String(localized: """
                This novel was taken down by an administrator, so this chapter cannot be published \
                until it is restored. Your text is saved.
                """)
        case .blankTitle: String(localized: "Give this chapter a title before publishing it.")
        case .blankBody: String(localized: "Write some text in this chapter before publishing it.")
        case .other(let error):
            (action == .unpublish
                ? String(localized: "Could not unpublish this chapter.")
                : String(localized: "Could not publish this chapter.")) + " " + error.writerMessage
        }
    }
}
