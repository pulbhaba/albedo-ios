import AlbedoKit
import Observation
import SwiftUI

/// A novel's page for its author. The rules live in `NovelDashboardState`
/// and `NovelFormState`; this runs the requests.
///
/// Writes (chapter actions, reorder, New chapter, settings, delete) are not
/// tied to the screen, so leaving never cancels a change the service may
/// already have applied; their answers still update this model.
@MainActor
@Observable
final class NovelDashboardModel {
    enum Section: Hashable {
        case chapters
        case settings
    }

    let novelId: String
    private(set) var state = NovelDashboardState()
    /// The settings form, made when the novel first loads.
    var form: NovelFormState?
    var section = Section.chapters
    private(set) var isDeleting = false
    private(set) var deleteError: ContentError?

    let cover: CoverUploadModel
    private let service: ManuscriptsService?
    private let username: String
    private let drafts: (any DraftStore)?

    init(novelId: String, service: ManuscriptsService?, username: String = "",
         drafts: (any DraftStore)? = FileDraftStore.standard()) {
        self.novelId = novelId
        self.service = service
        self.username = username
        self.drafts = drafts
        cover = CoverUploadModel(novelId: novelId, service: service)
        #if DEBUG
        // Debug fixtures for screenshots (`ALBEDO_FIXTURE_SECTION=settings`).
        if ProcessInfo.processInfo.environment["ALBEDO_FIXTURE_SECTION"] == "settings" {
            section = .settings
        }
        #endif
    }

    // MARK: Loading

    /// Loads the novel and its chapters; the page on screen stays until both
    /// answer. An answer that may predate a confirmed write is loaded again.
    func load() async {
        guard let service else { return }
        for _ in 0..<3 {
            let request = state.load()
            let novel: Manuscript
            let chapters: [ManuscriptChapter]
            do {
                async let loadedNovel = service.manuscript(novelId)
                async let loadedChapters = service.chapters(novelId: novelId)
                novel = try await loadedNovel
                chapters = try await loadedChapters
            } catch {
                if Task.isCancelled {
                    state.cancel(request)
                } else {
                    state.fail((error as? ManuscriptRequestError)?.error ?? .unreachable, for: request)
                }
                return
            }
            guard !Task.isCancelled else { return state.cancel(request) }
            switch state.receive(novel: novel, chapters: chapters, for: request) {
            case .shown:
                // Only an answer that is on screen updates the settings form.
                if form == nil {
                    form = NovelFormState(novel)
                } else {
                    form?.adopt(novel)
                }
                return
            case .dropped:
                return
            case .loadAgain:
                continue
            }
        }
    }

    private func reload() {
        Task { await load() }
    }

    // MARK: Chapters

    func run(_ action: ChapterAction, chapterId: String) {
        guard let service, state.start(action, chapterId: chapterId) != nil else { return }
        let novelId = novelId
        Task {
            do throws(ManuscriptRequestError) {
                switch action {
                case .publish, .publishChanges:
                    let chapter = try await service.publish(novelId: novelId, chapterId: chapterId)
                    state.succeeded(action, chapterId: chapterId, updated: chapter)
                case .unpublish:
                    let chapter = try await service.unpublish(novelId: novelId, chapterId: chapterId)
                    state.succeeded(action, chapterId: chapterId, updated: chapter)
                case .delete:
                    try await service.deleteChapter(novelId: novelId, chapterId: chapterId)
                    removeCopies(of: [chapterId])
                    state.succeeded(action, chapterId: chapterId, updated: nil)
                }
            } catch {
                if error.error == .signedOut {
                    state.cancelled(chapterId: chapterId)
                } else {
                    state.failed(action, chapterId: chapterId, error: error)
                }
            }
            // The novel's counts and state (Published, Taken down) may have changed.
            reload()
        }
    }

    func move(from: Int, to target: Int) {
        guard let service, let reorder = state.move(from: from, to: target) else { return }
        let novelId = novelId
        Task {
            do throws(ManuscriptRequestError) {
                let reply = try await service.reorder(novelId: novelId, chapterIds: reorder.chapterIds)
                state.reorderSucceeded(reorder, reply: reply)
                if case .moved(let title, let position) = state.notice {
                    announce(String(localized: "Moved “\(title)” to position \(position).", locale: .app))
                }
            } catch {
                state.reorderFailed(reorder, error: error.error == .signedOut ? nil : error.error)
                announce(String(localized: "The chapter order could not be saved."))
                reload()
            }
        }
    }

    /// Appends a chapter and returns it once the service has it.
    func newChapter() async -> ManuscriptChapter? {
        guard let service, state.startCreating() else { return nil }
        do throws(ManuscriptRequestError) {
            let chapter = try await service.createChapter(novelId: novelId)
            state.created(chapter)
            reload()
            return chapter
        } catch {
            state.createFailed(error.error == .signedOut ? nil : error.error)
            return nil
        }
    }

    func dismissNotice() {
        state.dismissNotice()
    }

    // MARK: Settings

    func saveSettings() {
        guard let service, let body = form?.submit() else { return }
        let novelId = novelId
        Task {
            do throws(ManuscriptRequestError) {
                let novel = try await service.update(novelId, body: body)
                form?.saved(novel)
                state.updateNovel(novel)
            } catch {
                if error.error == .signedOut {
                    form?.cancelled()
                } else {
                    form?.failed(NovelFormFailure(error))
                }
            }
        }
    }

    /// The cover was uploaded (the novel the service returned) or removed.
    func coverChanged(_ novel: Manuscript?) {
        if let novel {
            state.updateNovel(novel)
            form?.adopt(novel)
        }
        reload()
    }

    /// Deletes the novel; `true` once the service confirmed it.
    func deleteNovel() async -> Bool {
        guard let service, !isDeleting else { return false }
        isDeleting = true
        deleteError = nil
        defer { isDeleting = false }
        do throws(ManuscriptRequestError) {
            try await service.delete(novelId)
            removeCopies(of: state.chapters.map(\.chapterId))
            return true
        } catch {
            if error.error != .signedOut { deleteError = ContentError(error.error) }
            return false
        }
    }

    func clearDeleteError() {
        deleteError = nil
    }

    /// Local copies of deleted chapters have nothing to go back to.
    private func removeCopies(of chapterIds: [String]) {
        for chapterId in chapterIds {
            drafts?.removeCopies(for: DraftKey(username: username, novelId: novelId, chapterId: chapterId))
        }
    }

    private func announce(_ text: String) {
        AccessibilityNotification.Announcement(text).post()
    }
}
