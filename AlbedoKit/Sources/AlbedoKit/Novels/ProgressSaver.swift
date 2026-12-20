import Foundation

/// Body of `PUT /novels/{id}/progress`, with the novel it belongs to.
public struct ProgressInput: Equatable, Sendable {
    public let novelId: String
    public let chapterId: String
    /// Scroll fraction 0 to 1, or `nil` when unknown.
    public let position: Double?

    public init(novelId: String, chapterId: String, position: Double?) {
        self.novelId = novelId
        self.chapterId = chapterId
        self.position = position
    }
}

/// When reading progress is sent, as a state machine without clocks or
/// tasks so its rules can be tested directly:
///
/// - opening a chapter sends anything pending for the last one, then saves the
///   new one at position 0 (unless it restores the saved place);
/// - scrolling records the position and saves it at most once per interval;
/// - a flush (another chapter, the app going to the background or coming
///   back, leaving the reader) sends a position that has not been saved yet;
/// - a failed save is not counted as saved: the next timer or flush sends the
///   latest position again (once per trigger, never in a loop). A failure for
///   a chapter the reader has left is dropped, since a newer save replaces it.
public struct ProgressSchedule: Equatable, Sendable {
    /// Shortest time between two saves while scrolling.
    public static let interval: TimeInterval = 15

    public let interval: TimeInterval
    private var novelId = ""
    private var chapterId = ""
    private var position: Double?
    private var savedPosition: Double?
    private var lastSaveAt: Date?
    /// The last save of the current position failed; send it again.
    private var retryPending = false
    /// A timer is waiting to save the latest position.
    public private(set) var isTimerPending = false

    public init(interval: TimeInterval = ProgressSchedule.interval) {
        self.interval = interval
    }

    /// Positions are sent with four decimals; finer changes are not worth a request.
    public static func rounded(_ position: Double) -> Double {
        guard position.isFinite else { return 0 }
        return (min(max(position, 0), 1) * 10000).rounded() / 10000
    }

    /// The reader opened a chapter. Returns the saves to send, in order: the
    /// pending position of the previous chapter, then this chapter when
    /// `save` is true. With `save` false nothing is sent until the reader
    /// scrolls to a different position (see `Reader.openingPlan`).
    public mutating func open(
        novelId: String,
        chapterId: String,
        position: Double? = 0,
        save: Bool = true,
        now: Date
    ) -> [ProgressInput] {
        var sends = flush(now: now).map { [$0] } ?? []
        self.novelId = novelId
        self.chapterId = chapterId
        self.position = position.map(Self.rounded)
        if save {
            sends.append(markSent(now: now))
        } else {
            savedPosition = self.position
            retryPending = false
        }
        return sends
    }

    /// The reader scrolled the open chapter. Returns how long to wait before
    /// a timer saves the position, or `nil` when no timer needs to start.
    public mutating func scrolled(to position: Double, now: Date) -> TimeInterval? {
        guard !chapterId.isEmpty else { return nil }
        self.position = Self.rounded(position)
        guard !isTimerPending, hasUnsavedPosition else { return nil }
        isTimerPending = true
        guard let lastSaveAt else { return 0 }
        return max(lastSaveAt.addingTimeInterval(interval).timeIntervalSince(now), 0)
    }

    /// The timer ran out: the save to send, if the position still differs.
    public mutating func timerFired(now: Date) -> ProgressInput? {
        guard isTimerPending else { return nil }
        isTimerPending = false
        guard hasUnsavedPosition else { return nil }
        return markSent(now: now)
    }

    /// A position that has not been sent yet, to send now.
    public mutating func flush(now: Date) -> ProgressInput? {
        isTimerPending = false
        guard hasUnsavedPosition else { return nil }
        return markSent(now: now)
    }

    /// A save did not reach the server. When it was the latest save of the
    /// open chapter, that position counts as unsaved again.
    public mutating func failed(_ input: ProgressInput) {
        guard input.novelId == novelId, input.chapterId == chapterId, input.position == savedPosition else { return }
        retryPending = true
    }

    /// Whether the open chapter has a position the server does not have.
    public var hasUnsavedPosition: Bool {
        !chapterId.isEmpty && (position != savedPosition || retryPending)
    }

    /// Stops following the chapter (after a final `flush`).
    public mutating func close() {
        isTimerPending = false
        novelId = ""
        chapterId = ""
        position = nil
        savedPosition = nil
        retryPending = false
    }

    private mutating func markSent(now: Date) -> ProgressInput {
        savedPosition = position
        retryPending = false
        lastSaveAt = now
        return ProgressInput(novelId: novelId, chapterId: chapterId, position: position)
    }
}

/// Saves the reader's place to the server without flooding it, following
/// `ProgressSchedule`. Saves are sent one at a time in order, so an older
/// position never lands after a newer one. A failed save (other than an ended
/// session) leaves the position unsaved, so the next timer or flush sends it
/// again; the app flushes when it comes back to the foreground.
///
/// It lives on the main actor so the reader's scroll positions reach it
/// synchronously and in order.
@MainActor
public final class ProgressSaver {
    public typealias Save = @Sendable (ProgressInput) async throws -> Void
    public typealias Sleep = @Sendable (TimeInterval) async throws -> Void

    private var schedule: ProgressSchedule
    private let save: Save
    private let sleep: Sleep
    private let now: @Sendable () -> Date
    private var timer: Task<Void, Never>?
    /// Changes with every timer, so a cancelled one that already woke up does nothing.
    private var timerID = 0
    private var queue: Task<Void, Never>?

    public init(
        interval: TimeInterval = ProgressSchedule.interval,
        now: @escaping @Sendable () -> Date = { Date() },
        sleep: @escaping Sleep = { try await Task.sleep(nanoseconds: UInt64(max($0, 0) * 1_000_000_000)) },
        save: @escaping Save
    ) {
        schedule = ProgressSchedule(interval: interval)
        self.now = now
        self.sleep = sleep
        self.save = save
    }

    public func open(novelId: String, chapterId: String, position: Double? = 0, save: Bool = true) {
        cancelTimer()
        for input in schedule.open(novelId: novelId, chapterId: chapterId, position: position, save: save, now: now()) {
            enqueue(input)
        }
    }

    public func scrolled(to position: Double) {
        guard let wait = schedule.scrolled(to: position, now: now()) else { return }
        let sleep = sleep
        timerID += 1
        let id = timerID
        timer = Task { [weak self] in
            do {
                try await sleep(wait)
            } catch {
                return
            }
            self?.timerFired(id)
        }
    }

    /// Sends a position that has not been sent yet and waits for every save
    /// queued so far.
    public func flush() async {
        cancelTimer()
        if let input = schedule.flush(now: now()) {
            enqueue(input)
        }
        await queue?.value
    }

    /// Flushes, then stops following the chapter.
    public func close() async {
        await flush()
        schedule.close()
    }

    /// Waits for the saves queued so far (for tests).
    func idle() async {
        await queue?.value
    }

    private func timerFired(_ id: Int) {
        guard id == timerID else { return }
        timer = nil
        if let input = schedule.timerFired(now: now()) {
            enqueue(input)
        }
    }

    private func cancelTimer() {
        timer?.cancel()
        timer = nil
        timerID += 1
    }

    private func enqueue(_ input: ProgressInput) {
        let previous = queue
        let save = save
        queue = Task { [weak self] in
            await previous?.value
            do {
                try await save(input)
            } catch APIError.signedOut {
                // The session ended: there is nobody to save for.
            } catch {
                self?.schedule.failed(input)
            }
        }
    }
}
