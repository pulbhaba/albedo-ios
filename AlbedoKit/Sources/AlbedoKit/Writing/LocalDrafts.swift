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

/// Where a chapter's local copies live: one per account, novel and chapter,
/// so another account on the device never sees them.
public struct DraftKey: Equatable, Hashable, Sendable {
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
    /// An older copy offered for restoring, kept apart so new typing cannot overwrite it.
    var offered: String { primary + "\noffered" }
}

/// Stores local copies. Failures are ignored: the editor keeps the text in memory.
public protocol DraftStore: Sendable {
    func load(_ name: String) -> LocalDraft?
    func save(_ draft: LocalDraft, as name: String)
    func remove(_ name: String)
}

extension DraftStore {
    /// Stores `draft` as the chapter's unsaved copy (Debug fixtures).
    public func saveCopy(_ draft: LocalDraft, for key: DraftKey) {
        save(draft, as: key.primary)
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

    public func load(_ name: String) -> LocalDraft? {
        guard let data = try? Data(contentsOf: url(name)) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(LocalDraft.self, from: data)
    }

    public func save(_ draft: LocalDraft, as name: String) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(draft) else { return }
        do {
            try prepareDirectory()
            #if canImport(Darwin)
            try data.write(to: url(name), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            #else
            try data.write(to: url(name), options: .atomic)
            #endif
        } catch {
            // Storage full or unavailable: the text stays in memory.
        }
    }

    public func remove(_ name: String) {
        try? FileManager.default.removeItem(at: url(name))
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
    private var drafts: [String: LocalDraft] = [:]

    public init() {}

    public func load(_ name: String) -> LocalDraft? {
        lock.withLock { drafts[name] }
    }

    public func save(_ draft: LocalDraft, as name: String) {
        lock.withLock { drafts[name] = draft }
    }

    public func remove(_ name: String) {
        _ = lock.withLock { drafts.removeValue(forKey: name) }
    }

    public var count: Int {
        lock.withLock { drafts.count }
    }

    public var isEmpty: Bool {
        lock.withLock { drafts.isEmpty }
    }
}
