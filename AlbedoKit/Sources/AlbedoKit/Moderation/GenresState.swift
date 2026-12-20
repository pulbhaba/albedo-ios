import Foundation

/// A problem with a genre field: the app's own rule, or the service's answer.
public enum GenreFieldError: Equatable, Sendable {
    case rule(ModerationProblem)
    /// `409`: a genre with this slug exists (slugs are permanent, even when retired).
    case slugTaken(String)
}

/// The Add a genre form. The slug follows the name until the administrator edits it.
public struct GenreForm: Equatable, Sendable {
    public var name = ""
    public var slug = ""
    public var slugEdited = false
    public var nameError: GenreFieldError?
    public var slugError: GenreFieldError?
    /// A refusal that belongs to no single field.
    public var formError: ContentError?

    public init() {}
}

/// A rename in progress.
public struct GenreRename: Equatable, Sendable {
    public let slug: String
    public var name: String
    public var error: GenreFieldError?
}

/// A change to one genre: a new name, retired or brought back.
public struct GenreChange: Equatable, Sendable {
    public let slug: String
    public let name: String?
    public let retired: Bool?
}

/// A refused change to one genre, shown on its row.
public struct GenreRowError: Equatable, Sendable {
    public let slug: String
    public let error: ContentError
}

/// A confirmed change, shown once, with the genre's name.
public enum GenreDone: Equatable, Sendable {
    case added(String)
    case renamed(String)
    case retired(String)
    case restored(String)
}

/// Genres for administrators: the list (retired ones included, with novel
/// counts), Add a genre (slug and name checked first; `409` when the slug
/// exists), Rename, Retire and bring back.
///
/// - A change shows only when the service confirms it; a refusal shows on
///   its row or field and the genre stays as it was. One change per genre at
///   a time; Add waits while an add runs.
/// - Retiring a genre that novels use asks first; bringing one back never does.
/// - The list is empty only for `204` or an explicit empty list. A refresh
///   keeps the list; answers to an older load are dropped and a load that
///   overlapped a change is sent again.
public struct GenresState: Equatable, Sendable {
    public struct Request: Equatable, Sendable {
        let token: Int
        let revision: Int
    }

    public private(set) var items: [ModerationGenre] = []
    public private(set) var loaded = false
    public private(set) var isLoading = false
    public private(set) var error: ContentError?
    public private(set) var refreshError: ContentError?
    public private(set) var form = GenreForm()
    public private(set) var isAdding = false
    public private(set) var renaming: GenreRename?
    /// Genres with a change on its way; their controls wait.
    public private(set) var busy: Set<String> = []
    /// A genre used by novels, waiting for Retire to be confirmed.
    public private(set) var confirmingRetire: ModerationGenre?
    /// A refused change, shown on its genre's row.
    public private(set) var rowError: GenreRowError?
    public private(set) var done: GenreDone?

    private var token = 0
    private var revision = 0
    /// A genre whose add failed without a clear answer; a reload that lists it clears the failure.
    private var uncertainAdd: String?

    public init() {}

    public var phase: ListPhase {
        if !items.isEmpty { return .ready }
        if isLoading { return loaded ? .empty : .loading }
        if let error { return .error(error) }
        return loaded ? .empty : .loading
    }

    // MARK: Loading

    public mutating func load() -> Request {
        token += 1
        isLoading = true
        if !loaded { error = nil }
        refreshError = nil
        return Request(token: token, revision: revision)
    }

    public mutating func receive(_ answer: [ModerationGenre], for request: Request) -> LoadReceipt {
        guard request.token == token else { return .dropped }
        guard request.revision == revision else { return .loadAgain }
        isLoading = false
        loaded = true
        error = nil
        refreshError = nil
        var seen = Set<String>()
        items = answer.filter { seen.insert($0.slug).inserted }
        if let slug = uncertainAdd, let genre = items.first(where: { $0.slug == slug }) {
            // The add was applied after all.
            uncertainAdd = nil
            form = GenreForm()
            done = .added(genre.name)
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

    public mutating func doneShown() {
        done = nil
    }

    public mutating func dismissRowError() {
        rowError = nil
    }
}

// MARK: Add a genre

extension GenresState {
    public mutating func editName(_ name: String) {
        form.name = name
        if !form.slugEdited {
            form.slug = ModerationRules.suggestSlug(name)
            form.slugError = nil
        }
        if form.nameError != nil { form.nameError = ModerationRules.nameProblem(name).map(GenreFieldError.rule) }
        form.formError = nil
    }

    public mutating func editSlug(_ slug: String) {
        form.slug = slug
        form.slugEdited = !slug.isEmpty
        if form.slugError != nil { form.slugError = ModerationRules.slugProblem(slug).map(GenreFieldError.rule) }
        form.formError = nil
    }

    /// The trimmed slug and collapsed name to send, or `nil` when a field is
    /// not accepted (its problem shows) or an add already runs.
    public mutating func add() -> (slug: String, name: String)? {
        guard !isAdding else { return nil }
        let name = ModerationRules.genreName(form.name)
        let slug = AdminRules.trimmed(form.slug)
        form.nameError = ModerationRules.nameProblem(name).map(GenreFieldError.rule)
        form.slugError = ModerationRules.slugProblem(slug).map(GenreFieldError.rule)
        guard form.nameError == nil, form.slugError == nil else { return nil }
        isAdding = true
        form.formError = nil
        done = nil
        return (slug, name)
    }

    /// The service added the genre. It joins the list only when the list is
    /// loaded and current; otherwise returns `true`: load the list instead,
    /// so a partial list is never shown as complete.
    @discardableResult
    public mutating func added(_ genre: ModerationGenre) -> Bool {
        guard isAdding else { return false }
        isAdding = false
        revision += 1
        form = GenreForm()
        done = .added(genre.name)
        guard loaded, error == nil, !isLoading else { return true }
        items = items.filter { $0.slug != genre.slug } + [genre]
        return false
    }

    /// The add failed: `409` marks the slug taken, a `400` naming a field
    /// shows the app's own words for that field, anything else shows on the
    /// form. Returns whether to load again (the genre may have been added:
    /// no answer, an unreadable answer, a server error).
    @discardableResult
    public mutating func addFailed(_ failure: ModerationRequestError, slug: String, name: String) -> Bool {
        guard isAdding else { return false }
        isAdding = false
        revision += 1
        switch (failure.error.statusCode, failure.field) {
        case (409, _):
            form.slugError = .slugTaken(slug)
        case (400, "slug"):
            form.slugError = .rule(ModerationRules.slugProblem(slug) ?? .slugFormat)
        case (400, "name"):
            form.nameError = .rule(ModerationRules.nameProblem(name) ?? .nameInvisible)
        default:
            form.formError = ContentError(failure.error)
        }
        guard AdminRules.mayHaveApplied(failure.error) else { return false }
        uncertainAdd = slug
        return true
    }

    public mutating func addCancelled() {
        guard isAdding else { return }
        isAdding = false
        revision += 1
    }
}

// MARK: Rename, retire, bring back

extension GenresState {
    public mutating func startRename(_ slug: String) {
        guard !busy.contains(slug), let genre = items.first(where: { $0.slug == slug }) else { return }
        renaming = GenreRename(slug: slug, name: genre.name)
        rowError = nil
    }

    public mutating func editRename(_ name: String) {
        guard var rename = renaming else { return }
        rename.name = name
        if rename.error != nil { rename.error = ModerationRules.nameProblem(name).map(GenreFieldError.rule) }
        renaming = rename
    }

    public mutating func cancelRename() {
        renaming = nil
    }

    /// The rename to send; an unchanged name just closes the editor, a name
    /// that is not accepted shows its problem.
    public mutating func saveRename() -> GenreChange? {
        guard var rename = renaming, !busy.contains(rename.slug),
              let genre = items.first(where: { $0.slug == rename.slug })
        else { return nil }
        let name = ModerationRules.genreName(rename.name)
        if let problem = ModerationRules.nameProblem(name) {
            rename.error = .rule(problem)
            renaming = rename
            return nil
        }
        guard name != genre.name else {
            renaming = nil
            return nil
        }
        return begin(GenreChange(slug: genre.slug, name: name, retired: nil))
    }

    /// Retires or brings back a genre, or `nil` when it waits for a
    /// confirmation (retiring one that novels use) or is ignored.
    public mutating func setRetired(_ slug: String, retired: Bool) -> GenreChange? {
        guard !busy.contains(slug), let genre = items.first(where: { $0.slug == slug }),
              genre.retired != retired
        else { return nil }
        if retired, genre.novelCount > 0 {
            confirmingRetire = genre
            rowError = nil
            return nil
        }
        return begin(GenreChange(slug: slug, name: nil, retired: retired))
    }

    public mutating func confirmRetire() -> GenreChange? {
        guard let genre = confirmingRetire else { return nil }
        confirmingRetire = nil
        guard !busy.contains(genre.slug) else { return nil }
        return begin(GenreChange(slug: genre.slug, name: nil, retired: true))
    }

    public mutating func dismissRetire() {
        confirmingRetire = nil
    }

    private mutating func begin(_ change: GenreChange) -> GenreChange {
        busy.insert(change.slug)
        rowError = nil
        done = nil
        return change
    }

    /// The service confirmed the change; `genre` is its answer.
    public mutating func changed(_ change: GenreChange, genre: ModerationGenre) {
        guard busy.remove(change.slug) != nil else { return }
        revision += 1
        if let index = items.firstIndex(where: { $0.slug == change.slug }) { items[index] = genre }
        if change.name != nil {
            if renaming?.slug == change.slug { renaming = nil }
            done = .renamed(genre.name)
        } else {
            done = genre.retired ? .retired(genre.name) : .restored(genre.name)
        }
    }

    /// The change failed: the genre stays as it was. A refused name shows in
    /// the rename field in the app's words, anything else on the row. Returns
    /// whether to load again: the genre is gone (`404`), or the change may
    /// have been applied (no answer, an unreadable answer, a server error).
    public mutating func changeFailed(_ change: GenreChange, error failure: ModerationRequestError) -> Bool {
        guard busy.remove(change.slug) != nil else { return false }
        revision += 1
        if let name = change.name, var rename = renaming, rename.slug == change.slug,
           failure.error.statusCode == 400, failure.field == "name" || failure.field == nil {
            rename.error = .rule(ModerationRules.nameProblem(name) ?? .nameInvisible)
            renaming = rename
        } else {
            rowError = GenreRowError(slug: change.slug, error: ContentError(failure.error))
        }
        return failure.error.statusCode == 404 || AdminRules.mayHaveApplied(failure.error)
    }

    public mutating func changeCancelled(_ change: GenreChange) {
        guard busy.remove(change.slug) != nil else { return }
        revision += 1
    }
}
