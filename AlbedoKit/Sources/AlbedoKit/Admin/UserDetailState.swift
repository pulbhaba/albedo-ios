import Foundation

/// One account for administrators: its roles (a switch each) and whether it
/// is enabled.
///
/// - The screen shows the service's answer, never an optimistic change: a
///   switch moves only when the service confirms, so a refused change (such
///   as `409` for the last enabled administrator) leaves the account as it
///   was and shows the service's message under that control.
/// - Removing the administrator role and disabling ask first.
/// - One change at a time: another switch while one is saving is ignored.
/// - A refresh keeps the account shown; answers to an older load are
///   dropped, and a load that overlapped a finished change is sent again.
public struct UserDetailState: Equatable, Sendable {
    public struct Request: Equatable, Sendable {
        let token: Int
        let revision: Int
    }

    /// What a flipped switch leads to.
    public enum Step: Equatable, Sendable {
        /// Ask the administrator first (`confirming` is set).
        case confirm(UserChange)
        /// Send the change now (`saving` is set).
        case send(UserChange)
    }

    /// A change the service refused, shown under its control.
    public struct ChangeError: Equatable, Sendable {
        public let change: UserChange
        public let error: ContentError
    }

    public let username: String
    /// The account is the signed-in administrator's own.
    public let isOwnAccount: Bool
    public private(set) var user: AdminUser?
    public private(set) var isLoading = false
    public private(set) var error: ContentError?
    public private(set) var refreshError: ContentError?
    /// The change on its way; every switch waits until it answers.
    public private(set) var saving: UserChange?
    /// A change waiting for the administrator to confirm it.
    public private(set) var confirming: UserChange?
    public private(set) var changeError: ChangeError?

    private var token = 0
    private var revision = 0

    public init(username: String, signedIn: String?) {
        self.username = username
        isOwnAccount = AdminRules.isOwnAccount(username, signedIn: signedIn)
    }

    public var phase: DetailPhase {
        if user != nil { return .ready }
        if let error, !isLoading { return .error(error) }
        return .loading
    }

    /// The switches accept a change.
    public var isIdle: Bool {
        saving == nil && confirming == nil
    }

    // MARK: Loading

    public mutating func load() -> Request {
        token += 1
        isLoading = true
        if user == nil { error = nil }
        return Request(token: token, revision: revision)
    }

    public mutating func receive(_ user: AdminUser, for request: Request) -> LoadReceipt {
        guard request.token == token else { return .dropped }
        guard request.revision == revision else { return .loadAgain }
        isLoading = false
        self.user = user
        error = nil
        refreshError = nil
        // A failed change the service applied after all is no failure.
        if let failure = changeError, !failure.change.changes(user) { changeError = nil }
        return .shown
    }

    public mutating func fail(_ failure: APIError, for request: Request) {
        guard request.token == token else { return }
        isLoading = false
        let error = ContentError(failure)
        if user != nil, error != .notFound {
            refreshError = error
        } else {
            // Gone (or never loaded): nothing to keep.
            user = nil
            confirming = nil
            self.error = error
        }
    }

    public mutating func cancel(_ request: Request) {
        guard request.token == token else { return }
        isLoading = false
    }

    public mutating func dismissRefreshError() {
        refreshError = nil
    }

    // MARK: Changes

    /// A switch was flipped. Returns what to do, or `nil` when the change is
    /// ignored (another runs or waits, nothing would change, not loaded).
    public mutating func request(_ change: UserChange) -> Step? {
        guard let user, isIdle, change.changes(user) else { return nil }
        changeError = nil
        if change.needsConfirmation {
            confirming = change
            return .confirm(change)
        }
        saving = change
        return .send(change)
    }

    /// The administrator confirmed; returns the change to send.
    public mutating func confirm() -> UserChange? {
        guard let change = confirming, saving == nil else { return nil }
        confirming = nil
        saving = change
        return change
    }

    public mutating func dismissConfirm() {
        confirming = nil
    }

    /// The service confirmed the change; `user` is its answer.
    public mutating func succeeded(_ change: UserChange, user: AdminUser) {
        guard saving == change else { return }
        saving = nil
        revision += 1
        self.user = user
    }

    /// The change failed: the account stays as it was. Returns whether to
    /// load again, because the change may have been applied (no answer, an
    /// unreadable answer, a server error).
    @discardableResult
    public mutating func failed(_ change: UserChange, error failure: APIError) -> Bool {
        guard saving == change else { return false }
        saving = nil
        revision += 1
        let error = ContentError(failure)
        changeError = ChangeError(change: change, error: error)
        return AdminRules.mayHaveApplied(failure)
    }

    /// The request was cancelled before an answer (the session ended): nothing is claimed.
    public mutating func cancelled(_ change: UserChange) {
        guard saving == change else { return }
        saving = nil
        // The service may have applied it; the next load shows what it has.
        revision += 1
    }

    /// Whether the refused change was the last enabled administrator (`409`).
    public var isLastAdminError: Bool {
        changeError.map { AdminRules.isLastAdmin($0.error) } ?? false
    }
}
