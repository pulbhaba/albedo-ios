import Foundation

/// The editor's current text.
public struct EditorText: Equatable, Sendable {
    public var title: String
    public var body: String

    public init(title: String, body: String) {
        self.title = title
        self.body = body
    }
}

/// What the saver knows the service has.
public struct SavedText: Equatable, Sendable {
    public var title: String
    public var body: String
    public var updatedAt: String

    public init(title: String, body: String, updatedAt: String) {
        self.title = title
        self.body = body
        self.updatedAt = updatedAt
    }

    public init(_ draft: ChapterDraft) {
        self.init(title: draft.title, body: draft.body, updatedAt: draft.updatedAt)
    }
}

/// The editor's save status line (web `autosaveReducer`).
public struct AutosaveState: Equatable, Sendable {
    public enum Status: Equatable, Sendable {
        case idle
        case saving
        case saved
        /// The service could not be reached (or answered `5xx`); a retry is scheduled.
        case offline
        /// `409`: the chapter changed elsewhere; the writer decides.
        case conflict
        /// The save was refused; the writer can try again.
        case error(ContentError)
    }

    public enum Event: Equatable, Sendable {
        case edit
        /// The text matches the service again.
        case clean
        case start
        case saved(Date)
        case offline
        case conflict
        case error(ContentError)
    }

    public private(set) var status = Status.idle
    /// Text changed since the last save started.
    public private(set) var dirty = false
    public private(set) var savedAt: Date?
    /// Offline failures in a row.
    public private(set) var attempts = 0

    public init() {}

    public mutating func apply(_ event: Event) {
        switch event {
        case .edit:
            dirty = true
        case .clean:
            dirty = false
        case .start:
            status = .saving
            dirty = false
        case .saved(let date):
            status = .saved
            savedAt = date
            attempts = 0
        case .offline:
            status = .offline
            dirty = true
            attempts += 1
        case .conflict:
            status = .conflict
            dirty = true
            attempts = 0
        case .error(let error):
            status = .error(error)
            dirty = true
            attempts = 0
        }
    }

    /// Wait before the next offline retry: 2 s doubling up to 30 s.
    public static func retryDelay(attempts: Int) -> TimeInterval {
        min(30, 2 * pow(2, Double(max(0, attempts - 1))))
    }

    /// The status line.
    public var label: Label {
        switch status {
        case .saving: .saving
        case .offline: .offline
        case .conflict: .conflict
        case .error: .notSaved
        case .idle, .saved:
            if dirty { .unsaved } else if status == .saved, let savedAt { .saved(savedAt) } else { .allSaved }
        }
    }

    public enum Label: Equatable, Sendable {
        case saving
        case saved(Date)
        case offline
        case conflict
        case notSaved
        case unsaved
        case allSaved
    }
}

/// How a failed save is handled.
enum SaveFailure: Equatable {
    case conflict
    /// Worth retrying by itself: no answer, `408`, `429` or `5xx`.
    case offline
    case error(ContentError)

    init(_ failure: ManuscriptRequestError) {
        switch failure.error {
        case .unreachable:
            self = .offline
        case .status(409, _):
            self = .conflict
        case .status(let code, _) where code == 408 || code == 429 || code >= 500:
            self = .offline
        default:
            self = .error(ContentError(failure.error))
        }
    }
}
