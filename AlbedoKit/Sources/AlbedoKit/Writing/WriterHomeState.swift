import Foundation

/// My novels: the writer's novels with distinct loading, empty and error
/// states. Rows on screen stay while a refresh runs and when it fails (with
/// a notice); answers to older requests are dropped; a cancelled load shows
/// no error.
public struct WriterHomeState: Equatable, Sendable {
    public struct Request: Equatable, Sendable {
        let token: Int
    }

    public private(set) var items: [Manuscript] = []
    public private(set) var loaded = false
    public private(set) var isLoading = false
    /// A failed load with no rows to show.
    public private(set) var error: ContentError?
    /// A failed refresh while rows are shown.
    public private(set) var refreshError: ContentError?
    private var token = 0

    public init() {}

    public var phase: ListPhase {
        if !items.isEmpty { return .ready }
        if isLoading { return loaded && error == nil ? .empty : .loading }
        if let error { return .error(error) }
        return loaded ? .empty : .loading
    }

    public mutating func load() -> Request {
        token += 1
        isLoading = true
        return Request(token: token)
    }

    public mutating func receive(_ answer: [Manuscript], for request: Request) {
        guard request.token == token else { return }
        isLoading = false
        loaded = true
        error = nil
        refreshError = nil
        var seen = Set<String>()
        items = answer.filter { seen.insert($0.id).inserted }
    }

    public mutating func fail(_ failure: APIError, for request: Request) {
        guard request.token == token else { return }
        isLoading = false
        if !items.isEmpty {
            refreshError = ContentError(failure)
        } else {
            error = ContentError(failure)
        }
    }

    public mutating func cancel(_ request: Request) {
        guard request.token == token else { return }
        isLoading = false
    }

    /// A novel created or changed on another screen shows at once.
    public mutating func upsert(_ novel: Manuscript) {
        if let index = items.firstIndex(where: { $0.id == novel.id }) {
            items[index] = novel
        } else {
            items.insert(novel, at: 0)
        }
        loaded = true
    }

    /// A novel deleted on another screen goes at once.
    public mutating func remove(_ novelId: String) {
        items.removeAll { $0.id == novelId }
    }
}

/// The novel form for "New novel" and the novel settings: the fields, the
/// errors under them, and the save in progress.
public struct NovelFormState: Equatable, Sendable {
    public var form: NovelForm
    /// A tag typed but not added yet; Save adds it.
    public var tagInput = ""
    /// The values the service has (the starting values for a new novel).
    public private(set) var original: NovelForm
    public private(set) var errors: [NovelFormField: NovelFieldError] = [:]
    public private(set) var generalError: ContentError?
    public private(set) var isSaving = false
    /// The last save succeeded and nothing was edited since.
    public private(set) var didSave = false
    public let isNew: Bool
    /// The form as it was sent, so edits typed during the save survive its answer.
    private var submitted: NovelForm?

    /// A form for a new novel.
    public init() {
        form = NovelForm()
        original = NovelForm()
        isNew = true
    }

    /// The settings of an existing novel.
    public init(_ novel: Manuscript) {
        form = NovelForm(novel)
        original = form
        isNew = false
    }

    /// Whether the form differs from what the service has, including a typed tag.
    public var hasChanges: Bool {
        form.hasChanges(from: original) || hasPendingTag
    }

    var hasPendingTag: Bool {
        !NovelForm.normalizedTag(tagInput).isEmpty
    }

    /// Adds the typed tag (Return, a comma, leaving the field, or Save).
    public mutating func commitTag() {
        guard hasPendingTag else { return }
        form.addTags(String(tagInput.prefix(200)))
        tagInput = ""
        edited(.tags)
    }

    /// Whether Save may be pressed.
    public var canSubmit: Bool {
        !isSaving && (isNew || hasChanges)
    }

    /// Checks the form and returns the body to send, or `nil` when a field
    /// is not accepted or nothing changed. Marks the form as saving.
    public mutating func submit() -> [String: JSONValue]? {
        guard !isSaving else { return nil }
        commitTag()
        didSave = false
        generalError = nil
        errors = form.validate()
        guard errors.isEmpty else { return nil }
        let body = isNew ? form.createBody() : form.updateBody(from: original)
        guard !body.isEmpty else { return nil }
        isSaving = true
        submitted = form
        return body
    }

    /// The service saved the form. Fields edited while the save ran keep
    /// the writer's text; the others show the saved values.
    public mutating func saved(_ novel: Manuscript) {
        isSaving = false
        let fresh = NovelForm(novel)
        let sent = submitted ?? form
        submitted = nil
        original = fresh
        var merged = fresh
        if form.title != sent.title { merged.title = form.title }
        if form.synopsis != sent.synopsis { merged.synopsis = form.synopsis }
        if form.coverUrl != sent.coverUrl { merged.coverUrl = form.coverUrl }
        if form.genres != sent.genres { merged.genres = form.genres }
        if form.tags != sent.tags { merged.tags = form.tags }
        if form.completionStatus != sent.completionStatus { merged.completionStatus = form.completionStatus }
        if form.isbn != sent.isbn { merged.isbn = form.isbn }
        form = merged
        errors = [:]
        didSave = true
    }

    public mutating func failed(_ failure: NovelFormFailure) {
        isSaving = false
        submitted = nil
        switch failure {
        case .field(let field, let error): errors[field] = error
        case .general(let error): generalError = error
        }
    }

    /// The save was cancelled (the screen went away): no error.
    public mutating func cancelled() {
        isSaving = false
        submitted = nil
    }

    /// The writer changed `field`: its error and the saved notice go.
    public mutating func edited(_ field: NovelFormField) {
        errors[field] = nil
        didSave = false
    }

    /// "Discard changes".
    public mutating func reset() {
        form = original
        tagInput = ""
        errors = [:]
        generalError = nil
    }

    /// The novel was loaded again. Untouched forms show the new values;
    /// edits are kept, and only what differs from the new values is sent.
    public mutating func adopt(_ novel: Manuscript) {
        guard !isNew, !isSaving else { return }
        let fresh = NovelForm(novel)
        if !hasChanges { form = fresh }
        original = fresh
    }
}
