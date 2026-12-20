import Foundation

/// A chapter action on the novel page, each confirmed first.
public enum ChapterAction: Equatable, Sendable {
    case publish
    case publishChanges
    case unpublish
    case delete
}

/// Why a chapter action failed, for its message.
public enum ChapterActionFailure: Equatable, Sendable {
    /// `409` on publish: an administrator took the novel down.
    case takenDown
    /// `400 field: title` on publish.
    case blankTitle
    /// `400 field: body` on publish.
    case blankBody
    case other(ContentError)

    public init(_ action: ChapterAction, _ failure: ManuscriptRequestError) {
        let isPublish = action == .publish || action == .publishChanges
        switch (failure.error.statusCode, failure.field) {
        case (409, _) where isPublish: self = .takenDown
        case (400, "title") where isPublish: self = .blankTitle
        case (400, "body") where isPublish: self = .blankBody
        default: self = .other(ContentError(failure.error))
        }
    }
}

/// A novel's page for its author: the novel and its chapters, chapter
/// actions, reorder with rollback and New chapter. Rules:
///
/// - one write (action, reorder or new chapter) runs at a time;
/// - a failed write is never shown as done; a failed reorder restores the
///   previous order with a message;
/// - publishing is refused while the novel is taken down;
/// - a failed refresh keeps the page with a notice, stale answers are
///   dropped, and an answer that may predate a confirmed write is loaded again.
public struct NovelDashboardState: Equatable, Sendable {
    public struct Request: Equatable, Sendable {
        let token: Int
        let revision: Int
    }

    /// What happened to a load's answer.
    public enum Receipt: Equatable, Sendable {
        /// The answer is on screen.
        case shown
        /// A newer load started: the answer is out of date and was ignored.
        case dropped
        /// The answer may predate a confirmed write: load again.
        case loadAgain
    }

    public struct Reorder: Equatable, Sendable {
        public let chapterIds: [String]
        let token: Int
        let previous: [ManuscriptChapter]
        let title: String
        let position: Int
    }

    /// What the page reports after an action.
    public enum Notice: Equatable, Sendable {
        case done(ChapterAction, title: String)
        case failed(ChapterAction, title: String, ChapterActionFailure)
        case moved(title: String, position: Int)
        case reorderFailed(ContentError)
        case createFailed(ContentError)
    }

    public private(set) var novel: Manuscript?
    public private(set) var chapters: [ManuscriptChapter] = []
    public private(set) var isLoading = false
    /// A failed load with nothing to show.
    public private(set) var error: ContentError?
    /// A failed refresh while the page shows.
    public private(set) var refreshError: ContentError?
    /// The chapter whose action is running.
    public private(set) var busyChapterId: String?
    public private(set) var isReordering = false
    public private(set) var isCreating = false
    public private(set) var notice: Notice?

    private var token = 0
    private var revision = 0
    private var reorderToken = 0

    public init() {}

    public var phase: ListPhase {
        if novel != nil { return chapters.isEmpty ? .empty : .ready }
        if isLoading { return .loading }
        if let error { return .error(error) }
        return .loading
    }

    /// Whether a write may start now.
    public var isIdle: Bool {
        busyChapterId == nil && !isReordering && !isCreating
    }

    public var isTakenDown: Bool {
        novel?.isTakenDown ?? false
    }

    public var publishedCount: Int {
        chapters.filter { $0.status == .published }.count
    }

    // MARK: Loading

    public mutating func load() -> Request {
        token += 1
        isLoading = true
        return Request(token: token, revision: revision)
    }

    /// Shows an answer, unless a newer load started (`dropped`) or it may
    /// predate a write the service has since confirmed (`loadAgain`). While a
    /// write runs the chapters on screen stay (the write's answer updates them).
    public mutating func receive(
        novel: Manuscript,
        chapters: [ManuscriptChapter],
        for request: Request
    ) -> Receipt {
        guard request.token == token else { return .dropped }
        isLoading = false
        guard request.revision == revision else { return .loadAgain }
        self.novel = novel
        error = nil
        refreshError = nil
        // A new chapter that the answer does not list yet is added when its
        // request answers.
        if isIdle || isCreating {
            var seen = Set<String>()
            self.chapters = chapters.filter { seen.insert($0.chapterId).inserted }
        }
        return .shown
    }

    public mutating func fail(_ failure: APIError, for request: Request) {
        guard request.token == token else { return }
        isLoading = false
        if novel != nil, failure.statusCode != 404 {
            refreshError = ContentError(failure)
        } else {
            // Deleted elsewhere (or never loaded): nothing to keep.
            novel = nil
            chapters = []
            error = ContentError(failure)
        }
    }

    public mutating func cancel(_ request: Request) {
        guard request.token == token else { return }
        isLoading = false
    }

    /// The novel changed on its settings or cover (the answer of that save).
    public mutating func updateNovel(_ novel: Manuscript) {
        guard self.novel?.id == novel.id || self.novel == nil else { return }
        self.novel = novel
        revision += 1
    }

    public mutating func dismissNotice() {
        notice = nil
    }

    // MARK: Chapter actions

    /// Starts `action` on a chapter and returns it, or `nil` when another
    /// write runs, the chapter is gone, or publishing is refused.
    public mutating func start(_ action: ChapterAction, chapterId: String) -> ManuscriptChapter? {
        guard isIdle, let chapter = chapters.first(where: { $0.chapterId == chapterId }) else { return nil }
        if action == .publish || action == .publishChanges {
            guard !isTakenDown, chapter.publishAction != nil else { return nil }
        }
        if action == .unpublish, chapter.status != .published { return nil }
        busyChapterId = chapterId
        notice = nil
        return chapter
    }

    /// The service confirmed the action; `updated` is its chapter (none for delete).
    public mutating func succeeded(_ action: ChapterAction, chapterId: String, updated: ManuscriptChapter?) {
        guard busyChapterId == chapterId else { return }
        busyChapterId = nil
        revision += 1
        let title = chapters.first { $0.chapterId == chapterId }?.title ?? updated?.title ?? ""
        if action == .delete {
            chapters = Self.renumbered(chapters.filter { $0.chapterId != chapterId })
        } else if let updated, let index = chapters.firstIndex(where: { $0.chapterId == chapterId }) {
            chapters[index] = updated
        }
        notice = .done(action, title: title)
    }

    public mutating func failed(_ action: ChapterAction, chapterId: String, error: ManuscriptRequestError) {
        guard busyChapterId == chapterId else { return }
        busyChapterId = nil
        let title = chapters.first { $0.chapterId == chapterId }?.title ?? ""
        notice = .failed(action, title: title, ChapterActionFailure(action, error))
    }

    /// The action's request was cancelled before an answer: nothing is claimed.
    public mutating func cancelled(chapterId: String) {
        guard busyChapterId == chapterId else { return }
        busyChapterId = nil
        // The service may have applied it; the next load shows what it has.
        revision += 1
    }

    /// The chapter's number for readers once published: published chapters
    /// before it, plus one.
    public func readerNumber(of chapterId: String) -> Int {
        guard let chapter = chapters.first(where: { $0.chapterId == chapterId }) else { return 0 }
        return chapters.filter { $0.status == .published && $0.displayOrder < chapter.displayOrder }.count + 1
    }

    // MARK: Reorder

    /// Moves a chapter at once and returns the order to save, or `nil` when
    /// the move is not possible now.
    public mutating func move(from: Int, to target: Int) -> Reorder? {
        guard isIdle, from != target, chapters.indices.contains(from), chapters.indices.contains(target) else {
            return nil
        }
        let previous = chapters
        let title = chapters[from].title
        chapters = Self.renumbered(ChapterOrder.move(chapters, from: from, to: target))
        isReordering = true
        notice = nil
        reorderToken += 1
        return Reorder(
            chapterIds: chapters.map(\.chapterId), token: reorderToken, previous: previous,
            title: title, position: target + 1
        )
    }

    public mutating func reorderSucceeded(_ reorder: Reorder, reply: [ManuscriptChapter]?) {
        guard isReordering, reorder.token == reorderToken else { return }
        isReordering = false
        revision += 1
        chapters = ChapterOrder.afterReorder(reply: reply, sent: chapters)
        notice = .moved(title: reorder.title, position: reorder.position)
    }

    /// The order was refused or not sent: the previous order comes back.
    public mutating func reorderFailed(_ reorder: Reorder, error: APIError?) {
        guard isReordering, reorder.token == reorderToken else { return }
        isReordering = false
        chapters = reorder.previous
        if let error {
            notice = .reorderFailed(ContentError(error))
        } else {
            // Cancelled: the service may have applied it; reload to see.
            revision += 1
        }
    }

    // MARK: New chapter

    public mutating func startCreating() -> Bool {
        guard isIdle, novel != nil else { return false }
        isCreating = true
        notice = nil
        return true
    }

    public mutating func created(_ chapter: ManuscriptChapter) {
        guard isCreating else { return }
        isCreating = false
        revision += 1
        if !chapters.contains(where: { $0.chapterId == chapter.chapterId }) {
            chapters.append(chapter)
        }
    }

    public mutating func createFailed(_ error: APIError?) {
        guard isCreating else { return }
        isCreating = false
        if let error {
            notice = .createFailed(ContentError(error))
        } else {
            revision += 1
        }
    }

    // MARK: Helpers

    static func renumbered(_ chapters: [ManuscriptChapter]) -> [ManuscriptChapter] {
        chapters.enumerated().map { index, chapter in chapter.withDisplayOrder(index + 1) }
    }
}

extension ManuscriptChapter {
    func withDisplayOrder(_ order: Int) -> ManuscriptChapter {
        ManuscriptChapter(
            chapterId: chapterId, title: title, displayOrder: order, status: status,
            hasUnpublishedChanges: hasUnpublishedChanges, wordCount: wordCount,
            updatedAt: updatedAt, publishedAt: publishedAt
        )
    }
}
