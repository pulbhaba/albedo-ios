import Foundation

/// One moderated novel: its state, the last administrator's action, its
/// published chapters, and Take down (with a 1–500 character reason),
/// Change reason and Restore, each confirmed in a dialog.
///
/// - The novel shows the service's answer only: a refused action keeps the
///   dialog open with the reason, and the novel as it was. A second confirm
///   while one is on its way is ignored.
/// - A refresh keeps the novel shown; answers to an older load are dropped,
///   and a load that overlapped a finished action is sent again.
public struct ModeratedNovelState: Equatable, Sendable {
    public struct Request: Equatable, Sendable {
        let token: Int
        let revision: Int
    }

    /// The open confirmation.
    public enum Dialog: Equatable, Sendable {
        case takedown(TakedownDraft)
        case restore
    }

    /// An action to send.
    public enum Action: Equatable, Sendable {
        case takedown(reason: String)
        case restore
    }

    /// A confirmed action, shown once.
    public enum Done: Equatable, Sendable {
        case takenDown
        case reasonChanged
        case restored
    }

    public let novelId: String
    public private(set) var novel: ModeratedNovel?
    public private(set) var isLoading = false
    public private(set) var error: ContentError?
    public private(set) var refreshError: ContentError?
    public private(set) var dialog: Dialog?
    /// The action is on its way; the dialog's buttons wait.
    public private(set) var isActing = false
    /// Why the last action was refused; shown in the open dialog.
    public private(set) var actionError: ContentError?
    public private(set) var done: Done?

    private var token = 0
    private var revision = 0
    private var acting: Action?
    /// An action that failed without a clear answer; the reload shows whether it was applied.
    private var uncertain: Action?

    public init(novelId: String) {
        self.novelId = novelId
    }

    public var phase: DetailPhase {
        if novel != nil { return .ready }
        if let error, !isLoading { return .error(error) }
        return .loading
    }

    // MARK: Loading

    public mutating func load() -> Request {
        token += 1
        isLoading = true
        if novel == nil { error = nil }
        return Request(token: token, revision: revision)
    }

    public mutating func receive(_ novel: ModeratedNovel, for request: Request) -> LoadReceipt {
        guard request.token == token else { return .dropped }
        guard request.revision == revision else { return .loadAgain }
        isLoading = false
        self.novel = novel
        error = nil
        refreshError = nil
        if let action = uncertain {
            uncertain = nil
            closeIfApplied(action, novel: novel)
        }
        return .shown
    }

    /// The reload after an uncertain failure shows the action applied (here
    /// or by another administrator): the dialog closes as if it had succeeded.
    private mutating func closeIfApplied(_ action: Action, novel: ModeratedNovel) {
        guard let dialog, !isActing else { return }
        switch (action, dialog) {
        case (.takedown(let reason), .takedown(let draft))
            where novel.isTakenDown && novel.moderation.reason == reason:
            done = draft.changing ? .reasonChanged : .takenDown
        case (.restore, .restore) where !novel.isTakenDown:
            done = .restored
        default:
            return
        }
        self.dialog = nil
        actionError = nil
    }

    public mutating func fail(_ failure: APIError, for request: Request) {
        guard request.token == token else { return }
        isLoading = false
        let error = ContentError(failure)
        if novel != nil, error != .notFound {
            refreshError = error
        } else {
            // Gone for administrators (deleted, or never published): nothing to keep.
            novel = nil
            if !isActing { dialog = nil }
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

    // MARK: Actions

    /// Opens the takedown dialog; a novel already taken down starts from its reason.
    public mutating func openTakedown() {
        guard let novel, dialog == nil, !isActing else { return }
        let changing = novel.isTakenDown
        dialog = .takedown(TakedownDraft(reason: changing ? novel.moderation.reason ?? "" : "", changing: changing))
        actionError = nil
        done = nil
    }

    public mutating func openRestore() {
        guard novel?.isTakenDown == true, dialog == nil, !isActing else { return }
        dialog = .restore
        actionError = nil
        done = nil
    }

    public mutating func editReason(_ text: String) {
        guard case .takedown(var draft) = dialog else { return }
        draft.edit(text)
        dialog = .takedown(draft)
    }

    /// Closing the dialog waits while its action is on its way.
    public mutating func dismissDialog() {
        guard !isActing else { return }
        dialog = nil
        actionError = nil
    }

    public mutating func doneShown() {
        done = nil
    }

    /// Sends the open dialog's action, or `nil` when the reason is not
    /// accepted (its problem shows) or an action already runs.
    public mutating func confirm() -> Action? {
        guard !isActing, let dialog else { return nil }
        let action: Action
        switch dialog {
        case .takedown(var draft):
            guard let reason = draft.validated() else {
                self.dialog = .takedown(draft)
                return nil
            }
            action = .takedown(reason: reason)
        case .restore:
            action = .restore
        }
        isActing = true
        acting = action
        actionError = nil
        return action
    }

    /// The service confirmed the action; `answer` is the novel as it now is.
    public mutating func succeeded(_ action: Action, answer: ModeratedNovel) {
        guard isActing, acting == action else { return }
        let changing: Bool
        if case .takedown(let draft) = dialog { changing = draft.changing } else { changing = false }
        isActing = false
        acting = nil
        revision += 1
        // An action's answer has no chapter list; the chapters do not change with it.
        novel = answer.with(chapters: answer.chapters ?? novel?.chapters)
        dialog = nil
        switch action {
        case .takedown: done = changing ? .reasonChanged : .takenDown
        case .restore: done = .restored
        }
    }

    /// The service refused: the dialog stays open with the reason. Returns
    /// whether to load again (`404`: gone for administrators).
    ///
    /// A refused reason (`400` naming `reason`) shows under the reason in the
    /// app's words. Loads again when the novel is gone (`404`), changed
    /// elsewhere (`409`), or the action may have been applied (no answer, an
    /// unreadable answer, a server error); that reload closes the dialog if
    /// the novel already is as the action asked.
    public mutating func failed(_ action: Action, error failure: APIError, field: String? = nil) -> Bool {
        guard isActing, acting == action else { return false }
        isActing = false
        acting = nil
        revision += 1
        if failure.statusCode == 400, field == "reason", case .takedown(var draft) = dialog,
           case .takedown(let reason) = action {
            draft.refuse(ModerationRules.reasonProblem(reason) ?? .reasonInvisible)
            dialog = .takedown(draft)
            actionError = nil
            return false
        }
        actionError = ContentError(failure)
        if failure.statusCode == 409 || AdminRules.mayHaveApplied(failure) {
            uncertain = action
            return true
        }
        return failure.statusCode == 404
    }

    /// Cancelled before an answer (the session ended): nothing is claimed.
    public mutating func cancelled(_ action: Action) {
        guard isActing, acting == action else { return }
        isActing = false
        acting = nil
        revision += 1
    }
}

/// A published chapter as an administrator reads it, with Previous and Next.
/// Opening another chapter drops the answer for the one before.
public struct ModeratedChapterState: Equatable, Sendable {
    public struct Request: Equatable, Sendable {
        let token: Int
        public let chapterId: String
    }

    public private(set) var chapterId: String
    public private(set) var chapter: ChapterContent?
    public private(set) var error: ContentError?
    private var token = 0

    public init(chapterId: String) {
        self.chapterId = chapterId
    }

    public var phase: DetailPhase {
        if chapter != nil { return .ready }
        if let error { return .error(error) }
        return .loading
    }

    /// Loads `chapterId` (the current chapter when `nil`); what was shown goes.
    public mutating func open(_ chapterId: String? = nil) -> Request {
        token += 1
        self.chapterId = chapterId ?? self.chapterId
        chapter = nil
        error = nil
        return Request(token: token, chapterId: self.chapterId)
    }

    public mutating func receive(_ chapter: ChapterContent, for request: Request) {
        guard request.token == token else { return }
        self.chapter = chapter
    }

    public mutating func fail(_ failure: APIError, for request: Request) {
        guard request.token == token else { return }
        error = ContentError(failure)
    }
}
