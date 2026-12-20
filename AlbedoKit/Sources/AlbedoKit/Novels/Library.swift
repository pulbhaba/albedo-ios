import Foundation

/// The latest published chapter of a library novel.
public struct LatestChapter: Decodable, Equatable, Sendable {
    public let chapterId: String
    public let number: Int
    public let title: String
    public let publishedAt: String?

    public init(chapterId: String, number: Int, title: String, publishedAt: String?) {
        self.chapterId = chapterId
        self.number = number
        self.title = title
        self.publishedAt = publishedAt
    }

    enum CodingKeys: String, CodingKey {
        case chapterId, number, title, publishedAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        chapterId = try container.decodeFlexibleID(forKey: .chapterId)
        number = try container.decode(Int.self, forKey: .number)
        title = ((try? container.decodeIfPresent(String.self, forKey: .title)) ?? nil) ?? ""
        publishedAt = try? container.decodeIfPresent(String.self, forKey: .publishedAt)
    }
}

/// A novel in the reader's library (`GET /library`). The UI says "Library";
/// the service calls the relation a favorite.
///
/// The novel is required; an item without a readable novel makes the whole
/// answer malformed. Progress and the latest chapter are `nil` when missing or
/// unreadable, and the unread count is never negative.
public struct LibraryNovel: Decodable, Equatable, Identifiable, Sendable {
    public let novel: Novel
    public let favoritedAt: String?
    /// The reader's place, or `nil` before they start.
    public let progress: ReadingProgress?
    public let latestChapter: LatestChapter?
    /// Published chapters after the progress chapter, or all of them without progress.
    public let unreadChapterCount: Int

    public var id: String { novel.id }

    public init(
        novel: Novel,
        favoritedAt: String? = nil,
        progress: ReadingProgress? = nil,
        latestChapter: LatestChapter? = nil,
        unreadChapterCount: Int = 0
    ) {
        self.novel = novel
        self.favoritedAt = favoritedAt
        self.progress = progress
        self.latestChapter = latestChapter
        self.unreadChapterCount = max(unreadChapterCount, 0)
    }

    enum CodingKeys: String, CodingKey {
        case novel, favoritedAt, progress, latestChapter, unreadChapterCount
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        novel = try container.decode(Novel.self, forKey: .novel)
        favoritedAt = try? container.decodeIfPresent(String.self, forKey: .favoritedAt)
        progress = (try? container.decodeIfPresent(ReadingProgress.self, forKey: .progress)) ?? nil
        latestChapter = (try? container.decodeIfPresent(LatestChapter.self, forKey: .latestChapter)) ?? nil
        unreadChapterCount = container.decodeCount(forKey: .unreadChapterCount)
    }

    /// What the library row says about the reader's place.
    public var reading: LibraryReading {
        LibraryReading(self)
    }
}

/// The reader's place in a library novel, as the web's `libraryReading`
/// describes it.
public struct LibraryReading: Equatable, Sendable {
    public enum State: Equatable, Sendable {
        /// No saved progress: "Not started" and "Start reading".
        case notStarted
        /// Unread chapters remain.
        case reading
        /// Nothing unread.
        case caughtUp
    }

    public let state: State
    public let unread: Int
    /// An unread chapter was published after the reader last saved progress.
    public let hasNewChapter: Bool
    /// The progress chapter's number ("Read up to chapter N"); `nil` without
    /// progress or when the service sent none.
    public let chapterNumber: Int?
    /// Published chapters ("of M"): the novel's count, else the latest
    /// chapter's number; never below `chapterNumber`.
    public let totalChapters: Int
    /// The chapter "Continue reading" opens; `nil` without progress.
    public let continueChapterId: String?

    public init(_ item: LibraryNovel) {
        unread = item.unreadChapterCount
        let published = item.novel.publishedChapterCount > 0
            ? item.novel.publishedChapterCount
            : (item.latestChapter?.number ?? 0)
        guard let progress = item.progress else {
            state = .notStarted
            hasNewChapter = false
            chapterNumber = nil
            totalChapters = published
            continueChapterId = nil
            return
        }
        state = unread > 0 ? .reading : .caughtUp
        chapterNumber = progress.chapterNumber.flatMap { $0 > 0 ? $0 : nil }
        totalChapters = max(published, chapterNumber ?? 0)
        continueChapterId = progress.chapterId
        // Missing or unreadable times never count as newer.
        if unread > 0,
           let publishedAt = ServiceTime.parse(item.latestChapter?.publishedAt),
           let savedAt = ServiceTime.parse(progress.updatedAt) {
            hasNewChapter = publishedAt > savedAt
        } else {
            hasNewChapter = false
        }
    }
}

/// The library screen's list: loading, refresh, removal with Undo.
///
/// - Every load carries a token; an answer for an older load is ignored.
/// - An answer to a load sent before a removal or Undo was confirmed may be
///   out of date, so `receive` asks for another load instead of showing it.
/// - Removing takes the row off at once; a failed request puts it back where
///   it was, with a message. Undo is offered once the service confirmed the
///   removal, and only one removal or Undo runs at a time, so a novel is never
///   removed twice or brought back by a stale answer.
/// - Leaving the screen drops the Undo offer: coming back shows the library
///   as the service has it.
public struct LibraryState: Equatable, Sendable {
    /// A load to send.
    public struct Request: Equatable, Sendable {
        public let token: Int
        let revision: Int
    }

    /// A removed novel and where its row was: the novels that followed it,
    /// so it goes back before the first of them still listed, even after a
    /// refresh changed the list.
    public struct Removal: Equatable, Sendable {
        public let item: LibraryNovel
        let following: [String]
        /// The screen visit it started in (see `leave()`).
        let visit: Int
    }

    /// A failed action, shown above the list.
    public enum ActionFailure: Equatable, Sendable {
        case remove(title: String, error: ContentError)
        case undo(title: String, error: ContentError)
        case open(title: String, error: ContentError)
    }

    public private(set) var items: [LibraryNovel] = []
    /// False until the first answer arrives.
    public private(set) var loaded = false
    public private(set) var isLoading = false
    /// The failure of a load with no rows to show (shown in place of the list).
    public private(set) var error: ContentError?
    /// A failed refresh while rows are shown; the rows stay.
    public private(set) var refreshError: ContentError?
    /// The removal whose request is running; its row is already off the list.
    public private(set) var pendingRemoval: Removal?
    /// The confirmed removal that Undo can reverse.
    public private(set) var undo: Removal?
    public private(set) var isUndoing = false
    public private(set) var actionError: ActionFailure?

    private var token = 0
    /// Bumped each time the screen is left.
    private var visit = 0
    /// Bumped whenever the service confirms a change to the library.
    private var revision = 0

    public init() {}

    /// An empty library stays empty while it refreshes (the refresh control
    /// shows progress); a first load, or a retry after an error, shows loading.
    public var phase: ListPhase {
        if !items.isEmpty { return .ready }
        if isLoading { return loaded && error == nil ? .empty : .loading }
        if let error { return .error(error) }
        return loaded ? .empty : .loading
    }

    /// Whether a row may be removed now (no removal or Undo is running).
    public var canRemove: Bool {
        pendingRemoval == nil && !isUndoing
    }

    // MARK: Loading

    /// Loads the library. Rows already shown stay until the answer arrives.
    public mutating func load() -> Request {
        token += 1
        isLoading = true
        return Request(token: token, revision: revision)
    }

    /// Shows an answer. Returns `true` when the answer may predate a change
    /// the service has since confirmed: load again instead.
    public mutating func receive(_ answer: [LibraryNovel], for request: Request) -> Bool {
        guard request.token == token else { return false }
        isLoading = false
        guard request.revision == revision else { return true }
        loaded = true
        error = nil
        refreshError = nil
        var seen = Set<String>()
        // The row being removed stays off; duplicates are skipped.
        items = answer.filter { item in
            item.id != pendingRemoval?.item.id && item.id != undo?.item.id && seen.insert(item.id).inserted
        }
        return false
    }

    public mutating func fail(_ failure: APIError, for request: Request) {
        guard request.token == token else { return }
        isLoading = false
        if loaded, !items.isEmpty {
            refreshError = ContentError(failure)
        } else {
            error = ContentError(failure)
        }
    }

    /// The load was cancelled (the screen went away): nothing is shown.
    public mutating func cancel(_ request: Request) {
        guard request.token == token else { return }
        isLoading = false
    }

    // MARK: Removal

    /// Takes the novel off the list and returns it, or `nil` when it is not
    /// listed or another removal or Undo is running.
    public mutating func remove(_ novelId: String) -> LibraryNovel? {
        guard canRemove, let index = items.firstIndex(where: { $0.id == novelId }) else { return nil }
        let item = items.remove(at: index)
        pendingRemoval = Removal(item: item, following: items[index...].map(\.id), visit: visit)
        actionError = nil
        // A new removal replaces the previous Undo offer.
        undo = nil
        return item
    }

    /// The service removed the novel: offer Undo, unless the screen was left
    /// since the removal started (leaving ends the offer).
    public mutating func removeSucceeded(_ novelId: String) {
        guard let removal = pendingRemoval, removal.item.id == novelId else { return }
        pendingRemoval = nil
        if removal.visit == visit { undo = removal }
        revision += 1
    }

    /// The removal failed: the row comes back where it was, with a message.
    public mutating func removeFailed(_ novelId: String, error: APIError) {
        guard let removal = pendingRemoval, removal.item.id == novelId else { return }
        pendingRemoval = nil
        insert(removal)
        actionError = .remove(title: removal.item.novel.title, error: ContentError(error))
    }

    /// Starts Undo and returns the novel to add back, or `nil` when there is
    /// nothing to undo or Undo is already running.
    public mutating func startUndo() -> LibraryNovel? {
        guard let undo, !isUndoing else { return nil }
        isUndoing = true
        actionError = nil
        return undo.item
    }

    /// The service added the novel back: its row returns where it was.
    public mutating func undoSucceeded(_ novelId: String) {
        guard let removal = undo, removal.item.id == novelId, isUndoing else { return }
        isUndoing = false
        undo = nil
        insert(removal)
        revision += 1
    }

    /// Undo failed: the offer stays so it can be tried again.
    public mutating func undoFailed(_ novelId: String, error: APIError) {
        guard let removal = undo, removal.item.id == novelId, isUndoing else { return }
        isUndoing = false
        actionError = .undo(title: removal.item.novel.title, error: ContentError(error))
    }

    /// The screen was left: the Undo offer and action messages go away
    /// (an Undo already running still finishes).
    public mutating func leave() {
        visit += 1
        if !isUndoing { undo = nil }
        actionError = nil
    }

    // MARK: Opening

    /// Opening a novel to read failed.
    public mutating func openFailed(_ item: LibraryNovel, error: APIError) {
        actionError = .open(title: item.novel.title, error: ContentError(error))
    }

    public mutating func dismissActionError() {
        actionError = nil
    }

    /// Puts the row back before the first novel that followed it and is still
    /// listed, else at the end.
    private mutating func insert(_ removal: Removal) {
        guard !items.contains(where: { $0.id == removal.item.id }) else { return }
        let listed = items.map(\.id)
        let next = removal.following.lazy.compactMap { listed.firstIndex(of: $0) }.first
        items.insert(removal.item, at: next ?? items.count)
    }
}
