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

    private let send: Send
    private let sleep: Sleep
    private let now: @Sendable () -> Date
    private let store: (any DraftStore)?
    private let key: DraftKey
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
    private var localTimer: Task<Void, Never>?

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

    public var bodyChanged: Bool { text.body != saved.body }

    public var titlePending: Bool {
        let title = text.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return !title.isEmpty && title != saved.title
    }

    public var hasChanges: Bool { bodyChanged || titlePending }

    /// Nothing would be lost by leaving now.
    public var isClean: Bool { !hasChanges && running == nil }

    public var isOverwriting: Bool { overwriting }

    // MARK: Editing

    /// The writer changed the text.
    public func edit(_ text: EditorText) {
        self.text = text
        if hasChanges {
            state.apply(.edit)
        } else if state.status == .idle || state.status == .saved {
            state.apply(.clean)
        }
        scheduleLocalCopy()
        if state.status != .conflict || overwriting {
            schedule(autosaveDelay)
        }
    }

    /// Replaces the baseline and the text with a draft from the service (load, "Load the saved version").
    public func reset(_ draft: ChapterDraft) {
        cancelTimer()
        generation += 1
        saved = SavedText(draft)
        text = EditorText(title: draft.title, body: draft.body)
        overwriting = false
        wantTitle = false
        again = false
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
        let sendTitle = titlePending && (wantTitle || overwriting || titleReady)
        guard current.body != saved.body || sendTitle else { return true }
        let started = generation
        let overwrite = overwriting
        let title = sendTitle ? current.title.trimmingCharacters(in: .whitespacesAndNewlines) : nil
        state.apply(.start)
        do {
            let result = try await send(ChapterSaveInput(
                body: current.body, title: title, baseUpdatedAt: overwrite ? nil : saved.updatedAt
            ))
            guard started == generation else { return false }
            saved = SavedText(result)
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
            persistLocal()
            failed(error, overwrite: overwrite)
            return false
        }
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
            schedule(AutosaveState.retryDelay(attempts: state.attempts))
        case .error(let error):
            state.apply(.error(error))
        }
    }
}

extension ChapterSaver {
    // MARK: Local copies

    /// Copies unsaved text to the device, or clears the copy when nothing is unsaved.
    public func persistLocal() {
        localTimer?.cancel()
        localTimer = nil
        guard let store else { return }
        if hasChanges {
            store.save(LocalDraft(title: text.title, body: text.body, baseUpdatedAt: saved.updatedAt,
                                  storedAt: now()), as: key.primary)
        } else {
            store.remove(key.primary)
        }
    }

    /// The copy to offer when the chapter opens: the newest stored copy that
    /// differs from the service draft, moved apart so new typing cannot overwrite it.
    public func takeOfferedCopy() -> LocalDraft? {
        guard let store else { return nil }
        let server = EditorText(title: saved.title, body: saved.body)
        let copy = [store.load(key.primary), store.load(key.offered)]
            .compactMap { $0 }
            .filter { $0.differs(from: server) }
            .max { $0.storedAt < $1.storedAt }
        store.remove(key.primary)
        store.remove(key.offered)
        if let copy { store.save(copy, as: key.offered) }
        return copy
    }

    /// Keeps the current text as the offered copy (before loading the saved version).
    public func offerCurrentText() -> LocalDraft? {
        guard hasChanges, let store else { return nil }
        let copy = LocalDraft(title: text.title, body: text.body, baseUpdatedAt: saved.updatedAt, storedAt: now())
        store.save(copy, as: key.offered)
        return copy
    }

    /// The writer restored or discarded the offered copy.
    public func settleOfferedCopy() {
        store?.remove(key.offered)
    }

    // MARK: Timers

    private func schedule(_ delay: TimeInterval) {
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

    private func cancelTimer() {
        timer?.cancel()
        timer = nil
        timerID += 1
    }

    private func scheduleLocalCopy() {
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
