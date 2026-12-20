import Foundation

/// `runAction(requireSaved:)` found text that could not be saved.
public struct UnsavedChangesError: Error, Equatable, Sendable {}

/// Saves one chapter's working draft without losing text (web `ChapterSaver`):
///
/// - autosave 2 seconds after typing stops; at most one request in flight,
///   later requests wait and merge, and each sends the `updatedAt` the
///   previous one returned as `baseUpdatedAt`;
/// - unchanged text is not sent; the title is sent once the writer leaves
///   the title field (or with an explicit save);
/// - offline failures retry with backoff; a `409` stops saving until the
///   writer loads the saved version or keeps their text (saved again without
///   `baseUpdatedAt`, remembered until a save succeeds);
/// - unsaved text is copied to the device and cleared once saved; an older
///   copy offered for restoring is kept apart until the writer decides;
/// - `runAction` (publish, unpublish) waits for pending saves and holds new
///   ones until the action has answered.
@MainActor
public final class ChapterSaver {
    public typealias Send = @Sendable (ChapterSaveInput) async throws -> ChapterDraft
    public typealias Sleep = @Sendable (TimeInterval) async throws -> Void

    public static let autosaveDelay: TimeInterval = 2
    /// The service accepts titles up to 255 characters (Unicode scalars).
    public static let maxTitleLength = 255
    public static let localCopyDelay: TimeInterval = 0.4

    public private(set) var state = AutosaveState() {
        didSet { onState?(state) }
    }
    public private(set) var text: EditorText
    public private(set) var saved: SavedText
    /// False while the writer is still in the title field.
    public var titleReady = true
    public var onState: ((AutosaveState) -> Void)?
    public var onSaved: ((ChapterDraft) -> Void)?
    public var onConflict: (() -> Void)?
    /// The service refused the title (`400 field: title`); body saves go on
    /// without it until the writer edits the title. Its message is not kept:
    /// the app shows its own.
    public private(set) var isTitleRefused = false

    private let send: Send
    private let sleep: Sleep
    let now: @Sendable () -> Date
    let store: (any DraftStore)?
    let key: DraftKey
    private let autosaveDelay: TimeInterval
    private let localCopyDelay: TimeInterval

    private var overwriting = false
    private var wantTitle = false
    private var again = false
    private var running: Task<Bool, Never>?
    private var isHeld = false
    private var holdWaiters: [CheckedContinuation<Void, Never>] = []
    /// Changes on reset and dispose, so answers on their way are ignored.
    private var generation = 0
    private var timer: Task<Void, Never>?
    private var timerID = 0
    var localTimer: Task<Void, Never>?
    /// The service version a restored copy was based on: its next save is
    /// checked against it, so newer text elsewhere answers `409`.
    var restoreBase: String?
    /// A title the service refused; not sent again until the writer changes it.
    private var rejectedTitle: String?
    /// When the next offline retry is due.
    private var retryAt: Date?
    /// Whether the body differs from the saved one, worked out once per edit.
    private var bodyDiffers = false

    public init(
        draft: ChapterDraft,
        key: DraftKey,
        store: (any DraftStore)?,
        autosaveDelay: TimeInterval = ChapterSaver.autosaveDelay,
        localCopyDelay: TimeInterval = ChapterSaver.localCopyDelay,
        now: @escaping @Sendable () -> Date = { Date() },
        sleep: @escaping Sleep = { try await Task.sleep(nanoseconds: UInt64(max($0, 0) * 1_000_000_000)) },
        send: @escaping Send
    ) {
        saved = SavedText(draft)
        text = EditorText(title: draft.title, body: draft.body)
        self.key = key
        self.store = store
        self.autosaveDelay = autosaveDelay
        self.localCopyDelay = localCopyDelay
        self.now = now
        self.sleep = sleep
        self.send = send
    }

    // MARK: Text state

    public var bodyChanged: Bool { bodyDiffers }

    public var titlePending: Bool {
        let title = trimmedTitle
        return !title.isEmpty && title != saved.title
    }

    private var trimmedTitle: String {
        text.title.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The `baseUpdatedAt` of the next save.
    var conflictBase: String { restoreBase ?? saved.updatedAt }

    /// A title cut to the service limit.
    public static func limitedTitle(_ title: String) -> String {
        guard title.unicodeScalars.count > maxTitleLength else { return title }
        var scalars = String.UnicodeScalarView()
        scalars.append(contentsOf: title.unicodeScalars.prefix(maxTitleLength))
        return String(scalars)
    }

    public var hasChanges: Bool { bodyChanged || titlePending }

    /// Nothing would be lost by leaving now.
    public var isClean: Bool { !hasChanges && running == nil }

    public var isOverwriting: Bool { overwriting }

    // MARK: Editing

    /// The writer changed the text.
    public func edit(_ text: EditorText) {
        let titleChanged = text.title != self.text.title
        let bodyEdited = text.body != self.text.body
        self.text = EditorText(title: Self.limitedTitle(text.title), body: text.body)
        if bodyEdited { bodyDiffers = self.text.body != saved.body }
        if titleChanged, rejectedTitle != nil, trimmedTitle != rejectedTitle {
            rejectedTitle = nil
            isTitleRefused = false
        }
        if hasChanges {
            state.apply(.edit)
        } else if state.status == .idle || state.status == .saved {
            state.apply(.clean)
        }
        scheduleLocalCopy()
        if state.status != .conflict || overwriting {
            schedule(nextSaveDelay)
        }
    }

    /// While offline, typing does not bring the next retry forward.
    private var nextSaveDelay: TimeInterval {
        guard state.status == .offline, let retryAt else { return autosaveDelay }
        return max(autosaveDelay, retryAt.timeIntervalSince(now()))
    }

    /// Puts a stored copy back in the editor. Its first save is checked
    /// against the version the copy was based on, so if the chapter was
    /// saved elsewhere since, the writer sees the conflict instead of the
    /// newer text being replaced.
    public func restore(_ copy: LocalDraft) {
        if let base = copy.baseUpdatedAt, !base.isEmpty { restoreBase = base }
        let title = copy.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? text.title : copy.title
        edit(EditorText(title: title, body: copy.body))
    }

    /// Replaces the baseline and the text with a draft from the service (load, "Load the saved version").
    public func reset(_ draft: ChapterDraft) {
        cancelTimer()
        generation += 1
        saved = SavedText(draft)
        text = EditorText(title: draft.title, body: draft.body)
        bodyDiffers = false
        overwriting = false
        wantTitle = false
        again = false
        restoreBase = nil
        rejectedTitle = nil
        isTitleRefused = false
        retryAt = nil
        state = AutosaveState()
        persistLocal()
    }

    /// Stops timers and ignores answers still on their way (the editor closed).
    public func dispose() {
        persistLocal()
        cancelTimer()
        localTimer?.cancel()
        generation += 1
    }

    // MARK: Saving

    /// Saves what is pending; `true` once everything typed is on the service.
    @discardableResult
    public func request(includeTitle: Bool = false) async -> Bool {
        cancelTimer()
        if includeTitle { wantTitle = true }
        again = true
        let task: Task<Bool, Never>
        if let running {
            task = running
        } else {
            task = Task { await self.loop() }
            running = task
        }
        return await task.value
    }

    /// Saves now, title included.
    @discardableResult
    public func flush() async -> Bool {
        await request(includeTitle: true)
    }

    /// "Keep my text": saves without the conflict check until a save succeeds.
    @discardableResult
    public func overwrite() async -> Bool {
        overwriting = true
        return await flush()
    }

    /// Runs `action` once pending saves are done, holding new saves until it
    /// answers; its `updatedAt` becomes the next save's conflict check. With
    /// `requireSaved`, throws `UnsavedChangesError` instead when pending text
    /// could not be saved.
    public func runAction<Result>(
        requireSaved: Bool,
        updatedAt: (Result) -> String?,
        action: () async throws -> Result
    ) async throws -> Result {
        var savedAll: Bool
        repeat {
            savedAll = await flush()
        } while running != nil
        if requireSaved, !savedAll { throw UnsavedChangesError() }
        isHeld = true
        defer { release() }
        let result = try await action()
        if let stamp = updatedAt(result), !stamp.isEmpty {
            saved.updatedAt = stamp
            restoreBase = nil
        }
        return result
    }

    private func release() {
        isHeld = false
        let waiters = holdWaiters
        holdWaiters = []
        waiters.forEach { $0.resume() }
    }

    private func loop() async -> Bool {
        while again {
            again = false
            if isHeld {
                await withCheckedContinuation { holdWaiters.append($0) }
            }
            guard await saveOnce() else { break }
        }
        running = nil
        return !hasChanges && state.status != .conflict
    }

    /// One request; `false` stops the queue (failure, conflict or reset).
    private func saveOnce() async -> Bool {
        if state.status == .conflict, !overwriting { return false }
        let current = text
        let sendTitle = titlePending && trimmedTitle != rejectedTitle && (wantTitle || overwriting || titleReady)
        guard bodyDiffers || sendTitle else { return true }
        let started = generation
        let overwrite = overwriting
        let title = sendTitle ? trimmedTitle : nil
        state.apply(.start)
        do {
            let result = try await send(ChapterSaveInput(
                body: current.body, title: title, baseUpdatedAt: overwrite ? nil : conflictBase
            ))
            guard started == generation else { return false }
            saved = SavedText(result)
            bodyDiffers = text.body != saved.body
            restoreBase = nil
            retryAt = nil
            overwriting = false
            if title != nil { wantTitle = false }
            state.apply(.saved(now()))
            onSaved?(result)
            if hasChanges {
                state.apply(.edit)
                persistLocal()
                if bodyChanged, !again { schedule(autosaveDelay) }
            } else {
                store?.remove(key.primary)
            }
            return true
        } catch {
            guard started == generation else { return false }
            if let title, titleRefused(error, title: title) {
                // Keep saving the body without the refused title.
                again = true
                return true
            }
            persistLocal()
            failed(error, overwrite: overwrite)
            return false
        }
    }

    /// A `400` naming `title`: remember the refused title.
    private func titleRefused(_ error: any Error, title: String) -> Bool {
        guard let failure = error as? ManuscriptRequestError, failure.error.statusCode == 400,
              failure.field == "title"
        else { return false }
        rejectedTitle = title
        isTitleRefused = true
        state.apply(.error(ContentError(failure.error)))
        return true
    }

    private func failed(_ error: any Error, overwrite: Bool) {
        let failure = (error as? ManuscriptRequestError) ?? ManuscriptRequestError(.unreachable)
        switch SaveFailure(failure) {
        case .conflict where !overwrite:
            state.apply(.conflict)
            onConflict?()
        case .offline, .conflict:
            // Offline, or a conflict while overwriting (another save slipped
            // in): keep the choice and try again.
            state.apply(.offline)
            let delay = AutosaveState.retryDelay(attempts: state.attempts)
            retryAt = now().addingTimeInterval(delay)
            schedule(delay)
        case .error(let error):
            state.apply(.error(error))
        }
    }
}

extension ChapterSaver {
    // MARK: Timers

    func schedule(_ delay: TimeInterval) {
        cancelTimer()
        let sleep = sleep
        let id = timerID
        timer = Task { [weak self] in
            do {
                try await sleep(delay)
            } catch {
                return
            }
            guard let self, id == self.timerID else { return }
            self.timer = nil
            await self.request()
        }
    }

    func cancelTimer() {
        timer?.cancel()
        timer = nil
        timerID += 1
    }

    func scheduleLocalCopy() {
        guard localTimer == nil else { return }
        let sleep = sleep
        let delay = localCopyDelay
        localTimer = Task { [weak self] in
            guard (try? await sleep(delay)) != nil, let self else { return }
            self.localTimer = nil
            self.persistLocal()
        }
    }

    /// Waits until no save is running or scheduled (for tests).
    func settle() async {
        for _ in 0..<200 {
            if let running {
                _ = await running.value
            } else if let timer {
                await timer.value
            } else if let localTimer {
                await localTimer.value
            } else {
                return
            }
            await Task.yield()
        }
    }
}
