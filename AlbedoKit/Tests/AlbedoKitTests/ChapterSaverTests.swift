@testable import AlbedoKit
import Foundation
import Testing

/// A fake `PUT .../chapters/{cid}` that records each save and answers from a script.
private actor FakeServer {
    enum Answer {
        case ok
        case fail(APIError)
        case failField(APIError, String)
        /// Waits until `release()` before answering ok.
        case wait
    }

    private(set) var inputs: [ChapterSaveInput] = []
    private(set) var inFlight = 0
    private(set) var maxInFlight = 0
    private var script: [Answer]
    private var stamp = 0
    private var gate: CheckedContinuation<Void, Never>?

    init(_ script: [Answer] = []) {
        self.script = script
    }

    func handle(_ input: ChapterSaveInput) async throws -> ChapterDraft {
        inputs.append(input)
        inFlight += 1
        maxInFlight = max(maxInFlight, inFlight)
        defer { inFlight -= 1 }
        let answer = script.isEmpty ? .ok : script.removeFirst()
        switch answer {
        case .ok:
            break
        case .fail(let error):
            throw ManuscriptRequestError(error)
        case .failField(let error, let field):
            throw ManuscriptRequestError(error, field: field)
        case .wait:
            await withCheckedContinuation { gate = $0 }
        }
        stamp += 1
        return draft(title: input.title ?? "Chapter", body: input.body, updatedAt: "t\(stamp)")
    }

    func release() {
        gate?.resume()
        gate = nil
    }

    var isWaiting: Bool { gate != nil }
}

private func draft(title: String = "Chapter", body: String = "", updatedAt: String = "t0") -> ChapterDraft {
    ChapterDraft(
        chapter: ManuscriptChapter(chapterId: "c1", title: title, displayOrder: 1, updatedAt: updatedAt),
        body: body
    )
}

private let key = DraftKey(username: "ana", novelId: "n1", chapterId: "c1")

@MainActor
private func makeSaver(
    _ server: FakeServer,
    store: MemoryDraftStore = MemoryDraftStore(),
    delays: DelayLog = DelayLog()
) -> ChapterSaver {
    ChapterSaver(
        draft: draft(),
        key: key,
        store: store,
        autosaveDelay: 1.5,
        localCopyDelay: 0.4,
        sleep: { delay in await delays.record(delay) },
        send: { try await server.handle($0) }
    )
}

private actor DelayLog {
    private(set) var delays: [TimeInterval] = []
    func record(_ delay: TimeInterval) { delays.append(delay) }
}

@MainActor
struct ChapterSaverTests {
    @Test func autosavesAfterTheDelayWithBaseUpdatedAt() async {
        let server = FakeServer()
        let delays = DelayLog()
        let saver = makeSaver(server, delays: delays)
        saver.edit(EditorText(title: "Chapter", body: "One"))
        #expect(saver.state.dirty)
        await saver.settle()
        let inputs = await server.inputs
        #expect(inputs == [ChapterSaveInput(body: "One", baseUpdatedAt: "t0")])
        #expect(await delays.delays.contains(1.5))
        #expect(saver.state.status == .saved && !saver.state.dirty)
        #expect(saver.saved.updatedAt == "t1")
        saver.edit(EditorText(title: "Chapter", body: "One two"))
        await saver.settle()
        #expect(await server.inputs.last?.baseUpdatedAt == "t1")
    }

    @Test func keepsOneSaveInFlightAndSendsTheLatestTextAfterIt() async {
        let server = FakeServer([.wait, .ok])
        let saver = makeSaver(server)
        saver.edit(EditorText(title: "Chapter", body: "A"))
        let first = Task { await saver.request() }
        while !(await server.isWaiting) { await Task.yield() }
        saver.edit(EditorText(title: "Chapter", body: "AB"))
        let second = Task { await saver.request() }
        await Task.yield()
        await server.release()
        #expect(await first.value)
        #expect(await second.value)
        await saver.settle()
        let inputs = await server.inputs
        #expect(await server.maxInFlight == 1)
        #expect(inputs.map(\.body) == ["A", "AB"])
        #expect(inputs.map(\.baseUpdatedAt) == ["t0", "t1"])
    }

    @Test func doesNotSendUnchangedText() async {
        let server = FakeServer()
        let saver = makeSaver(server)
        #expect(await saver.flush())
        #expect(await server.inputs.isEmpty)
    }

    @Test func retriesOfflineWithBackoffThenClearsTheLocalCopy() async {
        let server = FakeServer([.fail(.unreachable), .fail(.status(503, message: "")), .ok])
        let store = MemoryDraftStore()
        let delays = DelayLog()
        let saver = makeSaver(server, store: store, delays: delays)
        saver.edit(EditorText(title: "Chapter", body: "Text"))
        await saver.settle()
        #expect(await server.inputs.count == 3)
        #expect(await delays.delays.filter { $0 != 0.4 && $0 != 1.5 } == [2, 4])
        #expect(saver.state.status == .saved)
        // Saved: the local copy is gone.
        #expect(store.load(key.primary) == nil)
    }

    @Test func aConflictStopsSavingUntilTheWriterKeepsTheirText() async {
        let server = FakeServer([.fail(.status(409, message: "Stale")), .ok])
        let saver = makeSaver(server)
        var conflicts = 0
        saver.onConflict = { conflicts += 1 }
        saver.edit(EditorText(title: "Chapter", body: "Mine"))
        let saved = await saver.request()
        #expect(!saved)
        #expect(saver.state.status == .conflict && conflicts == 1)
        saver.edit(EditorText(title: "Chapter", body: "Mine too"))
        await saver.settle()
        #expect(await server.inputs.count == 1)
        #expect(await saver.overwrite())
        let last = await server.inputs.last
        #expect(last?.baseUpdatedAt == nil)
        #expect(last?.body == "Mine too")
        #expect(!saver.isOverwriting)
    }

    @Test func loadingTheSavedVersionKeepsTheTextAsAnOfferedCopy() async {
        let server = FakeServer([.fail(.status(409, message: ""))])
        let store = MemoryDraftStore()
        let saver = makeSaver(server, store: store)
        saver.edit(EditorText(title: "Chapter", body: "Mine"))
        await saver.request()
        #expect(saver.offerCurrentText()?.body == "Mine")
        saver.reset(draft(body: "Theirs", updatedAt: "t9"))
        #expect(saver.state.status == .idle && saver.text.body == "Theirs")
        #expect(store.load(key.offered(0))?.body == "Mine")
        #expect(store.load(key.primary) == nil)
    }

    @Test func refusedSavesAreErrorsWithoutRetry() async {
        let server = FakeServer([.fail(.status(400, message: "Too long"))])
        let store = MemoryDraftStore()
        let saver = makeSaver(server, store: store)
        saver.edit(EditorText(title: "Chapter", body: "x"))
        await saver.settle()
        #expect(store.load(key.primary)?.body == "x")
        #expect(saver.state.status == .error(.server(status: 400, message: "Too long")))
        #expect(await server.inputs.count == 1)
        #expect(!saver.isClean)
    }

    @Test func titleWaitsForTheWriterToLeaveTheField() async {
        let server = FakeServer()
        let saver = makeSaver(server)
        saver.titleReady = false
        saver.edit(EditorText(title: "New title", body: "Body"))
        await saver.settle()
        #expect(await server.inputs.last?.title == nil)
        await saver.flush()
        #expect(await server.inputs.last?.title == "New title")
        #expect(saver.isClean)
    }

    @Test func anActionWaitsForSavesAndUpdatesTheConflictCheck() async throws {
        let server = FakeServer()
        let saver = makeSaver(server)
        saver.edit(EditorText(title: "Chapter", body: "Ready"))
        let stamp = try await saver.runAction(requireSaved: true, updatedAt: { $0 }, action: {
            let count = await server.inputs.count
            #expect(count == 1)
            return "published-stamp"
        })
        #expect(stamp == "published-stamp")
        saver.edit(EditorText(title: "Chapter", body: "Ready, edited"))
        await saver.settle()
        #expect(await server.inputs.last?.baseUpdatedAt == "published-stamp")
    }

    @Test func anActionIsRefusedWhenTextCouldNotBeSaved() async {
        let server = FakeServer([.fail(.status(400, message: ""))])
        let saver = makeSaver(server)
        saver.edit(EditorText(title: "Chapter", body: "x"))
        await #expect(throws: UnsavedChangesError.self) {
            try await saver.runAction(requireSaved: true, updatedAt: { (_: Int) in nil }, action: { 1 })
        }
    }

    @Test func offersEveryDifferingCopyNewestFirstAndDropsNone() {
        let store = MemoryDraftStore()
        store.save(LocalDraft(title: "Chapter", body: "older", baseUpdatedAt: "t0",
                              storedAt: Date(timeIntervalSince1970: 1)), as: key.offered(0))
        store.save(LocalDraft(title: "Chapter", body: "newer", baseUpdatedAt: "t0",
                              storedAt: Date(timeIntervalSince1970: 2)), as: key.primary)
        let saver = makeSaver(FakeServer(), store: store)
        let offer = saver.takeOfferedCopy()
        #expect(offer.copy?.body == "newer" && offer.waiting == 1)
        #expect(store.load(key.primary) == nil)
        #expect(store.load(key.offered(0))?.body == "newer")
        #expect(store.load(key.offered(1))?.body == "older")
        // Typing while the offer waits never touches the offered copies.
        saver.edit(EditorText(title: "Chapter", body: "typing"))
        saver.persistLocal()
        let next = saver.settleOfferedCopy()
        #expect(next.copy?.body == "older" && next.waiting == 0)
        #expect(saver.settleOfferedCopy().copy == nil)
        #expect(store.load(key.primary)?.body == "typing")
        // A copy equal to the service text is superseded.
        store.save(LocalDraft(title: "Chapter", body: "", baseUpdatedAt: nil, storedAt: Date()), as: key.offered(0))
        #expect(saver.takeOfferedCopy(includingTyping: false).copy == nil)
        #expect(store.load(key.offered(0)) == nil)
    }

    @Test func keepsCopiesThatCannotBeRead() {
        let store = MemoryDraftStore()
        store.storeUnreadable(as: key.primary)
        let saver = makeSaver(FakeServer(), store: store)
        let offer = saver.takeOfferedCopy()
        #expect(offer.copy == nil && offer.unreadable == 1)
        #expect(store.read(key.primary) == .missing)
        #expect(store.read(key.unreadable(0)) == .unreadable)
        // Try again: still kept, never deleted.
        #expect(saver.takeOfferedCopy().unreadable == 1)
        #expect(store.read(key.unreadable(0)) == .unreadable)
    }

    @Test func aRestoredCopyIsCheckedAgainstItsOwnBase() async {
        let server = FakeServer([.fail(.status(409, message: "Stale"))])
        let store = MemoryDraftStore()
        let saver = ChapterSaver(
            draft: draft(updatedAt: "t5"), key: key, store: store, autosaveDelay: 1.5,
            sleep: { _ in }, send: { try await server.handle($0) }
        )
        var conflicts = 0
        saver.onConflict = { conflicts += 1 }
        saver.restore(LocalDraft(title: "Chapter", body: "From before", baseUpdatedAt: "t0", storedAt: Date()))
        await saver.settle()
        let inputs = await server.inputs
        #expect(inputs.first?.baseUpdatedAt == "t0")
        #expect(inputs.first?.body == "From before")
        #expect(saver.state.status == .conflict && conflicts == 1)
        #expect(store.load(key.primary)?.baseUpdatedAt == "t0")
    }

    @Test func aRefusedTitleDoesNotBlockTheBody() async {
        let server = FakeServer([.failField(.status(400, message: "Title too long."), "title"), .ok, .ok])
        let saver = makeSaver(server)
        saver.edit(EditorText(title: "Bad title", body: "Body text"))
        await saver.flush()
        var inputs = await server.inputs
        #expect(inputs.map(\.title) == ["Bad title", nil])
        #expect(inputs.last?.body == "Body text")
        #expect(saver.titleError == "Title too long.")
        // Not sent again until the writer changes it.
        saver.edit(EditorText(title: "Bad title", body: "Body text, more"))
        await saver.settle()
        inputs = await server.inputs
        #expect(inputs.last?.title == nil)
        saver.edit(EditorText(title: "Good title", body: "Body text, more"))
        #expect(saver.titleError == nil)
        await saver.flush()
        #expect(await server.inputs.last?.title == "Good title")
    }

    @Test func titlesAreLimitedTo255Characters() {
        let saver = makeSaver(FakeServer())
        saver.edit(EditorText(title: String(repeating: "ක", count: 300), body: ""))
        #expect(saver.text.title.unicodeScalars.count == 255)
    }

    @Test func typingWhileOfflineKeepsTheBackoff() async {
        let server = FakeServer([.fail(.unreachable)])
        let delays = DelayLog()
        let saver = ChapterSaver(
            draft: draft(), key: key, store: nil, autosaveDelay: 1.5,
            sleep: { delay in
                await delays.record(delay)
                // Retries wait (cancellable); the autosave pause does not.
                if delay >= 1.6 { try await Task.sleep(nanoseconds: 60_000_000_000) }
            },
            send: { try await server.handle($0) }
        )
        saver.edit(EditorText(title: "Chapter", body: "a"))
        await saver.request()
        #expect(saver.state.status == .offline)
        saver.edit(EditorText(title: "Chapter", body: "ab"))
        let last = await delays.delays.last ?? 0
        #expect(last > 1.6 && last <= 2)
    }

    @Test func localCopiesSurviveARestartOnDisk() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let copy = LocalDraft(title: "T", body: "ලියූ පාඨය", baseUpdatedAt: "t1",
                              storedAt: Date(timeIntervalSince1970: 1_800_000_000))
        FileDraftStore(directory: directory).save(copy, as: key.primary)
        #expect(FileDraftStore(directory: directory).load(key.primary) == copy)
        let other = DraftKey(username: "bob", novelId: "n1", chapterId: "c1")
        #expect(FileDraftStore(directory: directory).load(other.primary) == nil)
        let names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        #expect(names.allSatisfy { !$0.contains("ana") })
        FileDraftStore(directory: directory).remove(key.primary)
        #expect(FileDraftStore(directory: directory).load(key.primary) == nil)
    }

    @Test func retryDelaysDoubleUpToThirtySeconds() {
        #expect((1...6).map { AutosaveState.retryDelay(attempts: $0) } == [2, 4, 8, 16, 30, 30])
    }

    @Test func statusLabels() {
        var state = AutosaveState()
        #expect(state.label == .allSaved)
        state.apply(.edit)
        #expect(state.label == .unsaved)
        state.apply(.start)
        #expect(state.label == .saving)
        let date = Date(timeIntervalSince1970: 10)
        state.apply(.saved(date))
        #expect(state.label == .saved(date))
        state.apply(.offline)
        #expect(state.label == .offline)
        state.apply(.conflict)
        #expect(state.label == .conflict)
    }
}
