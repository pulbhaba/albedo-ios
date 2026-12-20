import Foundation

/// Unsaved chapter text kept on the device until the service has it.
public struct LocalDraft: Codable, Equatable, Sendable {
    public let title: String
    public let body: String
    /// `updatedAt` of the service draft this text was based on.
    public let baseUpdatedAt: String?
    public let storedAt: Date

    public init(title: String, body: String, baseUpdatedAt: String?, storedAt: Date) {
        self.title = title
        self.body = body
        self.baseUpdatedAt = baseUpdatedAt
        self.storedAt = storedAt
    }

    /// Worth offering: it differs from what the service has.
    public func differs(from server: EditorText) -> Bool {
        body != server.body || (!title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && title != server.title)
    }
}

/// Where a chapter's local copies live: one set per account, novel and
/// chapter, so another account on the device never sees them.
public struct DraftKey: Equatable, Hashable, Sendable {
    /// Copies waiting for the writer's decision, and unreadable files kept aside.
    static let slots = 4

    public let username: String
    public let novelId: String
    public let chapterId: String

    public init(username: String, novelId: String, chapterId: String) {
        self.username = username
        self.novelId = novelId
        self.chapterId = chapterId
    }

    /// The copy written while typing.
    var primary: String { "\(username)\n\(novelId)\n\(chapterId)" }
    /// Copies offered for restoring, newest first, kept apart so new typing cannot overwrite them.
    func offered(_ index: Int) -> String { primary + "\noffered\(index)" }
    /// Files that could not be read, kept (never deleted by the editor) so a later attempt can open them.
    func unreadable(_ index: Int) -> String { primary + "\nunreadable\(index)" }

    var offeredSlots: [String] { (0..<Self.slots).map(offered) }
    var unreadableSlots: [String] { (0..<Self.slots).map(unreadable) }
    var allSlots: [String] { [primary] + offeredSlots + unreadableSlots }
}

/// The result of reading one stored copy.
public enum DraftRead: Equatable, Sendable {
    case missing
    case copy(LocalDraft)
    /// The file exists but could not be read or decoded (for example while
    /// the device is locked, or after a format change). It is kept.
    case unreadable
}

/// Stores local copies. A failed write leaves the text in memory.
public protocol DraftStore: Sendable {
    func read(_ name: String) -> DraftRead
    /// `true` when the copy was written.
    @discardableResult func save(_ draft: LocalDraft, as name: String) -> Bool
    func remove(_ name: String)
    /// Renames a stored file without reading it; `true` on success.
    @discardableResult func move(_ name: String, to target: String) -> Bool
}

extension DraftStore {
    /// The copy, or `nil` when it is missing or unreadable.
    public func load(_ name: String) -> LocalDraft? {
        if case .copy(let draft) = read(name) { return draft }
        return nil
    }

    /// Stores `draft` as the chapter's unsaved copy (Debug fixtures).
    public func saveCopy(_ draft: LocalDraft, for key: DraftKey) {
        save(draft, as: key.primary)
    }

    /// Removes every copy of a chapter that no longer exists (deleted, or `404`).
    public func removeCopies(for key: DraftKey) {
        key.allSlots.forEach(remove)
    }
}

/// Local copies as files in an app-private directory (Application Support,
/// excluded from backups), protected until the device is first unlocked
/// after a restart, so a save while the app goes to the background still works.
/// File names are hashes, so they do not reveal the account or novel.
public struct FileDraftStore: DraftStore {
    let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    /// `Application Support/ChapterDrafts`.
    public static func standard() -> FileDraftStore? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        return FileDraftStore(directory: base.appendingPathComponent("ChapterDrafts", isDirectory: true))
    }

    func url(_ name: String) -> URL {
        let hex = SHA256.hash(Array(name.utf8)).map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent(hex + ".json")
    }

    public func read(_ name: String) -> DraftRead {
        let file = url(name)
        guard FileManager.default.fileExists(atPath: file.path) else { return .missing }
        guard let data = try? Data(contentsOf: file) else { return .unreadable }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let draft = try? decoder.decode(LocalDraft.self, from: data) else { return .unreadable }
        return .copy(draft)
    }

    @discardableResult
    public func save(_ draft: LocalDraft, as name: String) -> Bool {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(draft) else { return false }
        do {
            try prepareDirectory()
            #if canImport(Darwin)
            try data.write(to: url(name), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            #else
            try data.write(to: url(name), options: .atomic)
            #endif
            return true
        } catch {
            // Storage full or unavailable: the text stays in memory.
            return false
        }
    }

    public func remove(_ name: String) {
        try? FileManager.default.removeItem(at: url(name))
    }

    @discardableResult
    public func move(_ name: String, to target: String) -> Bool {
        let destination = url(target)
        try? FileManager.default.removeItem(at: destination)
        return (try? FileManager.default.moveItem(at: url(name), to: destination)) != nil
    }

    private func prepareDirectory() throws {
        guard !FileManager.default.fileExists(atPath: directory.path) else { return }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        #if canImport(Darwin)
        var folder = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? folder.setResourceValues(values)
        #endif
    }
}

/// An in-memory store for tests and previews.
public final class MemoryDraftStore: DraftStore, @unchecked Sendable {
    private let lock = NSLock()
    private var drafts: [String: DraftRead] = [:]

    public init() {}

    public func read(_ name: String) -> DraftRead {
        lock.withLock { drafts[name] ?? .missing }
    }

    @discardableResult
    public func save(_ draft: LocalDraft, as name: String) -> Bool {
        lock.withLock { drafts[name] = .copy(draft) }
        return true
    }

    public func remove(_ name: String) {
        _ = lock.withLock { drafts.removeValue(forKey: name) }
    }

    @discardableResult
    public func move(_ name: String, to target: String) -> Bool {
        lock.withLock {
            guard let value = drafts.removeValue(forKey: name) else { return false }
            drafts[target] = value
            return true
        }
    }

    /// Puts a file that cannot be read under `name` (tests).
    public func storeUnreadable(as name: String) {
        lock.withLock { drafts[name] = .unreadable }
    }

    public var count: Int {
        lock.withLock { drafts.count }
    }

    public var isEmpty: Bool {
        lock.withLock { drafts.isEmpty }
    }
}
