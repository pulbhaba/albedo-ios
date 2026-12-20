import Foundation

/// Approve or reject one request, with an optional reason the requester sees.
public struct Resolution: Equatable, Sendable {
    public let request: WriterRequest
    public let approve: Bool
    public var reason: String

    public init(request: WriterRequest, approve: Bool, reason: String = "") {
        self.request = request
        self.approve = approve
        self.reason = reason
    }

    public var reasonTooLong: Bool {
        AdminRules.length(AdminRules.trimmed(reason)) > AdminRules.maxResolutionReason
    }

    /// The reason to send; `nil` when blank.
    public var sentReason: String? {
        let text = AdminRules.trimmed(reason)
        return text.isEmpty ? nil : text
    }
}

/// The result of a resolution, shown once.
public enum RequestMessage: Equatable, Sendable {
    case resolved(username: String, approved: Bool)
    case failed(username: String, approve: Bool, error: ContentError)
}

/// Writer requests (`/admin/promotions`) for one status at a time, Pending first.
///
/// - The list is empty only when the service answers `204` or an explicit `[]`.
/// - A refresh keeps the list; answers to an older load or another status
///   are dropped, and a load that overlapped a confirmed resolution is sent again.
/// - A resolution is applied only when the service confirms it: the request
///   then shows its new status (or leaves the list it no longer matches); a
///   refusal is reported and the request stays as it was. A second tap
///   while one is on its way is ignored.
public struct WriterRequestsState: Equatable, Sendable {
    public struct Request: Equatable, Sendable {
        let token: Int
        let revision: Int
        public let status: RoleRequest.Status
    }

    /// A resolution on its way.
    public struct Submission: Equatable, Sendable {
        public let requestId: String
        public let username: String
        public let approve: Bool
        public let reason: String?
    }

    public private(set) var status: RoleRequest.Status = .pending
    public private(set) var items: [WriterRequest] = []
    public private(set) var loaded = false
    public private(set) var isLoading = false
    public private(set) var error: ContentError?
    public private(set) var refreshError: ContentError?
    /// The sheet asking for a reason before approving or rejecting.
    public private(set) var resolving: Resolution?
    /// Requests with a resolution on their way; their buttons are disabled.
    public private(set) var busy: Set<String> = []
    public private(set) var message: RequestMessage?

    private var token = 0
    private var revision = 0
    /// The request whose resolution failed; a reload that shows it resolved clears the failure.
    private var failedRequestId: String?

    public init() {}

    public var phase: ListPhase {
        if !items.isEmpty { return .ready }
        if isLoading { return loaded ? .empty : .loading }
        if let error { return .error(error) }
        return loaded ? .empty : .loading
    }

    public var needsLoad: Bool {
        !loaded && !isLoading && error == nil
    }

    // MARK: Loading

    /// The first load, Try again, or a refresh (the rows stay until it answers).
    public mutating func load() -> Request {
        token += 1
        isLoading = true
        if !loaded { error = nil }
        refreshError = nil
        return Request(token: token, revision: revision, status: status)
    }

    /// Shows another status; `nil` when it is already shown.
    public mutating func select(_ status: RoleRequest.Status) -> Request? {
        guard status != self.status else { return nil }
        self.status = status
        items = []
        loaded = false
        error = nil
        refreshError = nil
        return load()
    }

    public mutating func receive(_ answer: [WriterRequest], for request: Request) -> LoadReceipt {
        guard request.token == token else { return .dropped }
        guard request.revision == revision else { return .loadAgain }
        isLoading = false
        loaded = true
        error = nil
        refreshError = nil
        var seen = Set<String>()
        items = answer.filter { seen.insert($0.id).inserted }
        if let id = failedRequestId, !items.contains(where: { $0.id == id && $0.status == .pending }),
           case .failed? = message, status == .pending {
            // Resolved after all (or elsewhere): the failure no longer holds.
            message = nil
            failedRequestId = nil
        }
        return .shown
    }

    public mutating func fail(_ failure: APIError, for request: Request) {
        guard request.token == token else { return }
        isLoading = false
        if loaded {
            refreshError = ContentError(failure)
        } else {
            error = ContentError(failure)
        }
    }

    public mutating func cancel(_ request: Request) {
        guard request.token == token else { return }
        isLoading = false
    }

    public mutating func dismissRefreshError() {
        refreshError = nil
    }

    // MARK: Resolving

    /// Opens the reason sheet for a pending request.
    public mutating func startResolution(requestId: String, approve: Bool) {
        guard resolving == nil, !busy.contains(requestId),
              let request = items.first(where: { $0.id == requestId }), request.status == .pending
        else { return }
        message = nil
        resolving = Resolution(request: request, approve: approve)
    }

    public mutating func editReason(_ reason: String) {
        resolving?.reason = reason
    }

    public mutating func cancelResolution() {
        resolving = nil
    }

    /// Sends the open resolution; a reason over the limit keeps the sheet open.
    public mutating func submitResolution() -> Submission? {
        guard let resolution = resolving, !resolution.reasonTooLong,
              !busy.contains(resolution.request.id)
        else { return nil }
        resolving = nil
        message = nil
        busy.insert(resolution.request.id)
        return Submission(
            requestId: resolution.request.id,
            username: resolution.request.username,
            approve: resolution.approve,
            reason: resolution.sentReason
        )
    }

    /// The service resolved the request; `answer` is the request as it now is.
    public mutating func resolved(_ submission: Submission, answer: WriterRequest) {
        guard busy.remove(submission.requestId) != nil else { return }
        revision += 1
        if answer.status == status {
            if let index = items.firstIndex(where: { $0.id == submission.requestId }) { items[index] = answer }
        } else {
            items.removeAll { $0.id == submission.requestId }
        }
        message = .resolved(username: submission.username, approved: answer.status == .approved)
        failedRequestId = nil
    }

    /// The resolution failed; the request stays as it was. Returns whether to
    /// load again: it was resolved or removed elsewhere (`400`, `404`), or it
    /// may have been applied (no answer, an unreadable answer, a server error).
    public mutating func resolveFailed(_ submission: Submission, error failure: APIError) -> Bool {
        guard busy.remove(submission.requestId) != nil else { return false }
        revision += 1
        let error = ContentError(failure)
        message = .failed(username: submission.username, approve: submission.approve, error: error)
        failedRequestId = submission.requestId
        return failure.statusCode == 400 || failure.statusCode == 404 || AdminRules.mayHaveApplied(failure)
    }

    /// Cancelled before an answer (the session ended): nothing is claimed.
    public mutating func resolveCancelled(_ submission: Submission) {
        guard busy.remove(submission.requestId) != nil else { return }
        revision += 1
    }

    public mutating func dismissMessage() {
        message = nil
    }
}

/// The number of pending writer requests on the Admin tab. `nil` until known
/// (the tab then shows no number rather than a wrong one); a failed count
/// keeps the last known one. Only the newest answer counts.
public struct PendingRequestCount: Equatable, Sendable {
    public struct Request: Equatable, Sendable {
        let token: Int
    }

    public private(set) var count: Int?
    private var token = 0

    public init() {}

    public mutating func load() -> Request {
        token += 1
        return Request(token: token)
    }

    public mutating func receive(_ requests: [WriterRequest], for request: Request) {
        guard request.token == token else { return }
        count = requests.filter { $0.status == .pending }.count
    }

    /// The Pending list just loaded with `value` requests: newer than any count on its way.
    public mutating func set(_ value: Int) {
        token += 1
        count = value
    }

    /// The session ended or changed account.
    public mutating func reset() {
        token += 1
        count = nil
    }
}
