@testable import AlbedoKit
import Foundation
import Testing

struct ProgressScheduleTests {
    private let start = Date(timeIntervalSince1970: 1000)

    private func input(_ chapterId: String, _ position: Double?) -> ProgressInput {
        ProgressInput(novelId: "n1", chapterId: chapterId, position: position)
    }

    @Test func savesANewChapterAtTheTop() {
        var schedule = ProgressSchedule()
        #expect(schedule.open(novelId: "n1", chapterId: "c1", now: start) == [input("c1", 0)])
    }

    @Test func doesNotResetTheRestoredChapter() {
        var schedule = ProgressSchedule()
        #expect(schedule.open(novelId: "n1", chapterId: "c2", position: 0.4, save: false, now: start).isEmpty)
        // Restoring lands on the saved position: nothing new to save.
        #expect(schedule.scrolled(to: 0.40001, now: start) == nil)
        #expect(schedule.flush(now: start) == nil)
    }

    @Test func savesScrollingAtMostEveryInterval() {
        var schedule = ProgressSchedule()
        _ = schedule.open(novelId: "n1", chapterId: "c1", now: start)
        // Saved at open: the first scroll waits for the rest of the interval.
        #expect(schedule.scrolled(to: 0.1, now: start.addingTimeInterval(5)) == 10)
        // While the timer waits, more scrolling only moves the position.
        #expect(schedule.scrolled(to: 0.2, now: start.addingTimeInterval(6)) == nil)
        #expect(schedule.scrolled(to: 0.3, now: start.addingTimeInterval(9)) == nil)
        #expect(schedule.timerFired(now: start.addingTimeInterval(15)) == input("c1", 0.3))
        // Long after the last save, the next save goes at once.
        #expect(schedule.scrolled(to: 0.6, now: start.addingTimeInterval(60)) == 0)
        #expect(schedule.timerFired(now: start.addingTimeInterval(60)) == input("c1", 0.6))
    }

    @Test func skipsUnchangedPositions() {
        var schedule = ProgressSchedule()
        _ = schedule.open(novelId: "n1", chapterId: "c1", now: start)
        #expect(schedule.scrolled(to: 0.00001, now: start.addingTimeInterval(20)) == nil)
        #expect(schedule.scrolled(to: 0.5, now: start.addingTimeInterval(20)) == 0)
        #expect(schedule.scrolled(to: 0, now: start.addingTimeInterval(20)) == nil)
        // Back where it was saved before the timer ran: nothing to send.
        #expect(schedule.timerFired(now: start.addingTimeInterval(20)) == nil)
    }

    @Test func flushesBeforeTheNextChapter() {
        var schedule = ProgressSchedule()
        _ = schedule.open(novelId: "n1", chapterId: "c1", now: start)
        _ = schedule.scrolled(to: 0.8, now: start.addingTimeInterval(1))
        let sends = schedule.open(novelId: "n1", chapterId: "c2", now: start.addingTimeInterval(2))
        #expect(sends == [input("c1", 0.8), input("c2", 0)])
        // The old timer has nothing left to do.
        #expect(schedule.timerFired(now: start.addingTimeInterval(16)) == nil)
    }

    @Test func flushesWhenTheAppLeaves() {
        var schedule = ProgressSchedule()
        _ = schedule.open(novelId: "n1", chapterId: "c1", now: start)
        _ = schedule.scrolled(to: 0.33333333, now: start.addingTimeInterval(1))
        #expect(schedule.flush(now: start.addingTimeInterval(2)) == input("c1", 0.3333))
        #expect(schedule.flush(now: start.addingTimeInterval(3)) == nil)
        schedule.close()
        #expect(schedule.scrolled(to: 0.9, now: start.addingTimeInterval(4)) == nil)
        #expect(schedule.flush(now: start.addingTimeInterval(4)) == nil)
    }

    @Test func resendsAFailedSave() {
        var schedule = ProgressSchedule()
        _ = schedule.open(novelId: "n1", chapterId: "c1", now: start)
        _ = schedule.scrolled(to: 0.5, now: start.addingTimeInterval(20))
        let sent = schedule.timerFired(now: start.addingTimeInterval(20))
        #expect(sent == input("c1", 0.5))
        schedule.failed(input("c1", 0.5))
        #expect(schedule.hasUnsavedPosition)
        // The next flush (background, foreground, leaving) sends it again, once.
        #expect(schedule.flush(now: start.addingTimeInterval(30)) == input("c1", 0.5))
        #expect(schedule.flush(now: start.addingTimeInterval(31)) == nil)
    }

    @Test func retriesWithTheLatestPosition() {
        var schedule = ProgressSchedule()
        _ = schedule.open(novelId: "n1", chapterId: "c1", now: start)
        _ = schedule.scrolled(to: 0.5, now: start.addingTimeInterval(20))
        _ = schedule.timerFired(now: start.addingTimeInterval(20))
        _ = schedule.scrolled(to: 0.7, now: start.addingTimeInterval(21))
        // The 0.5 save fails after the reader moved on: 0.7 is what goes next.
        schedule.failed(input("c1", 0.5))
        #expect(schedule.flush(now: start.addingTimeInterval(22)) == input("c1", 0.7))
    }

    @Test func dropsFailuresForAChapterTheReaderLeft() {
        var schedule = ProgressSchedule()
        _ = schedule.open(novelId: "n1", chapterId: "c1", now: start)
        _ = schedule.open(novelId: "n1", chapterId: "c2", now: start)
        schedule.failed(input("c1", 0))
        #expect(!schedule.hasUnsavedPosition)
        #expect(schedule.flush(now: start) == nil)
    }

    @Test func aFailedOpeningSaveIsSentAgain() {
        var schedule = ProgressSchedule()
        _ = schedule.open(novelId: "n1", chapterId: "c1", now: start)
        schedule.failed(input("c1", 0))
        #expect(schedule.scrolled(to: 0, now: start.addingTimeInterval(1)) == 14)
        #expect(schedule.timerFired(now: start.addingTimeInterval(15)) == input("c1", 0))
    }

    @Test func roundsPositions() {
        #expect(ProgressSchedule.rounded(0.123456) == 0.1235)
        #expect(ProgressSchedule.rounded(-1) == 0)
        #expect(ProgressSchedule.rounded(3) == 1)
        #expect(ProgressSchedule.rounded(.infinity) == 0)
    }
}

/// Records saves; each can be made to fail.
private actor SaveLog {
    var inputs: [ProgressInput] = []
    var failNext = false

    func record(_ input: ProgressInput) throws {
        inputs.append(input)
        if failNext {
            failNext = false
            throw APIError.unreachable
        }
    }

    func setFailNext() {
        failNext = true
    }
}

/// A sleep that only returns when the test releases it.
private final class ManualSleep: @unchecked Sendable {
    private let lock = NSLock()
    private var waiting: [CheckedContinuation<Void, Error>] = []
    private(set) var requested: [TimeInterval] = []

    func sleep(_ seconds: TimeInterval) async throws {
        try await withCheckedThrowingContinuation { continuation in
            lock.withLock {
                requested.append(seconds)
                waiting.append(continuation)
            }
        }
    }

    var pending: Int {
        lock.withLock { waiting.count }
    }

    func releaseAll() {
        let continuations = lock.withLock {
            defer { waiting.removeAll() }
            return waiting
        }
        continuations.forEach { $0.resume() }
    }
}

@MainActor
struct ProgressSaverTests {
    @Test func sendsInOrderAndIgnoresFailures() async {
        let log = SaveLog()
        let saver = ProgressSaver(sleep: { _ in }, save: { try await log.record($0) })
        await log.setFailNext()
        saver.open(novelId: "n1", chapterId: "c1")
        saver.scrolled(to: 0.5)
        await saver.flush()
        saver.open(novelId: "n1", chapterId: "c2")
        await saver.idle()
        #expect(await log.inputs.map(\.chapterId) == ["c1", "c1", "c2"])
        #expect(await log.inputs.map(\.position) == [0, 0.5, 0])
    }

    @Test func savesScrollingWhenTheTimerRuns() async throws {
        let log = SaveLog()
        let sleeper = ManualSleep()
        let saver = ProgressSaver(sleep: { try await sleeper.sleep($0) }, save: { try await log.record($0) })
        saver.open(novelId: "n1", chapterId: "c1", position: 0.2, save: false)
        saver.scrolled(to: 0.3)
        saver.scrolled(to: 0.4)
        try await waitUntil { sleeper.pending == 1 }
        #expect(sleeper.requested == [0])
        #expect(await log.inputs.isEmpty)
        sleeper.releaseAll()
        try await waitUntil { await log.inputs.count == 1 }
        #expect(await log.inputs == [ProgressInput(novelId: "n1", chapterId: "c1", position: 0.4)])
    }

    @Test func aFailedSaveIsRepeatedByTheNextFlush() async {
        let log = SaveLog()
        let saver = ProgressSaver(sleep: { _ in }, save: { try await log.record($0) })
        await log.setFailNext()
        saver.open(novelId: "n1", chapterId: "c1", position: 0.3, save: false)
        saver.scrolled(to: 0.6)
        await saver.flush()
        await saver.flush()
        #expect(await log.inputs.map(\.position) == [0.6, 0.6])
        await saver.flush()
        #expect(await log.inputs.count == 2)
    }

    @Test func anEndedSessionIsNotRetried() async {
        let log = SaveLog()
        let saver = ProgressSaver(sleep: { _ in }, save: { input in
            try await log.record(input)
            throw APIError.signedOut
        })
        saver.open(novelId: "n1", chapterId: "c1")
        await saver.flush()
        await saver.flush()
        #expect(await log.inputs.count == 1)
    }

    @Test func closingSendsThePendingPosition() async {
        let log = SaveLog()
        let saver = ProgressSaver(sleep: { _ in }, save: { try await log.record($0) })
        saver.open(novelId: "n1", chapterId: "c1", position: 0, save: false)
        saver.scrolled(to: 0.7)
        await saver.close()
        #expect(await log.inputs.map(\.position) == [0.7])
        saver.scrolled(to: 0.9)
        await saver.flush()
        #expect(await log.inputs.count == 1)
    }
}

/// Polls `condition` for up to two seconds.
private func waitUntil(_ condition: @Sendable () async -> Bool) async throws {
    for _ in 0..<200 {
        if await condition() { return }
        try await Task.sleep(nanoseconds: 10_000_000)
    }
    Issue.record("Timed out waiting for a condition")
}
