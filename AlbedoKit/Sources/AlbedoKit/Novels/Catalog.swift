import Foundation

/// The catalog order.
public enum CatalogSort: String, CaseIterable, Sendable {
    case updated
    case popular
    case new
    case title
}

/// What the catalog shows: search text, genre, completion status and order.
public struct CatalogFilters: Equatable, Hashable, Sendable {
    /// The service accepts search text up to 100 characters.
    public static let maxSearchLength = 100
    /// Novels per request (`limit`).
    public static let pageSize = 20
    /// The service accepts offsets up to 100000.
    public static let maxOffset = 100_000

    public var query: String
    /// A genre slug, empty for all genres.
    public var genre: String
    public var status: CompletionStatus?
    public var sort: CatalogSort

    public init(query: String = "", genre: String = "", status: CompletionStatus? = nil, sort: CatalogSort = .updated) {
        self.query = query
        self.genre = genre
        self.status = status
        self.sort = sort
    }

    /// The search text as sent: trimmed and cut to the service limit.
    public var searchText: String {
        String(query.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.maxSearchLength))
    }

    /// Whether anything narrows the results (the order does not).
    public var isFiltered: Bool {
        !searchText.isEmpty || !genre.isEmpty || status != nil
    }

    /// The filters without search, genre or status, keeping the order.
    public var cleared: CatalogFilters {
        CatalogFilters(sort: sort)
    }

    /// `GET /novels` query items; unset filters are left out.
    public func queryItems(offset: Int, limit: Int = pageSize) -> [URLQueryItem] {
        var items: [URLQueryItem] = []
        let text = searchText
        if !text.isEmpty { items.append(URLQueryItem(name: "q", value: text)) }
        if !genre.isEmpty { items.append(URLQueryItem(name: "genre", value: genre)) }
        if let status { items.append(URLQueryItem(name: "status", value: status.rawValue)) }
        items.append(URLQueryItem(name: "sort", value: sort.rawValue))
        items.append(URLQueryItem(name: "limit", value: String(min(max(limit, 1), 100))))
        items.append(URLQueryItem(name: "offset", value: String(min(max(offset, 0), Self.maxOffset))))
        return items
    }
}

/// Which state a list shows, as the web app's `listStatus` decides it: a list
/// that already shows rows keeps them while it refreshes; a list with no rows
/// yet shows loading rather than an empty message that may be stale.
public enum ListPhase: Equatable, Sendable {
    case loading
    case empty
    case error(ContentError)
    case ready
}

/// The catalog's loaded pages for "load more" scrolling.
///
/// Each request carries a token; an answer for an older request (the filters
/// changed meanwhile) is ignored. A `400` naming `genre` or `offset` resets
/// that filter instead of showing an error, as on the web.
public struct CatalogFeed: Equatable, Sendable {
    /// A request to send.
    public struct Request: Equatable, Sendable {
        public let token: Int
        public let filters: CatalogFilters
        public let offset: Int
    }

    public private(set) var filters: CatalogFilters
    public private(set) var items: [Novel] = []
    public private(set) var total = 0
    /// False until the first page arrives.
    public private(set) var loadedFirstPage = false
    public private(set) var isLoading = false
    /// The failure of the first page (shown in place of the list).
    public private(set) var error: ContentError?
    /// The failure of a later page (shown under the rows, with retry).
    public private(set) var moreError: ContentError?
    /// A failed pull to refresh while rows are shown; the rows stay.
    public private(set) var refreshError: ContentError?

    private var nextOffset = 0
    private var token = 0
    private var reachedEnd = false

    public init(filters: CatalogFilters = CatalogFilters()) {
        self.filters = filters
    }

    /// Whether more novels can be requested.
    public var hasMore: Bool {
        loadedFirstPage && !reachedEnd && nextOffset < total && nextOffset <= CatalogFilters.maxOffset
    }

    /// Nothing is shown, loading or failed: the first page still has to be
    /// requested (for example after a cancelled request).
    public var needsLoad: Bool {
        !loadedFirstPage && !isLoading && error == nil
    }

    public var phase: ListPhase {
        if !items.isEmpty { return .ready }
        if isLoading || !loadedFirstPage && error == nil { return .loading }
        if let error { return .error(error) }
        return .empty
    }

    /// Starts again from the first page with `filters`.
    public mutating func reload(_ filters: CatalogFilters) -> Request {
        self.filters = filters
        items = []
        total = 0
        loadedFirstPage = false
        error = nil
        moreError = nil
        refreshError = nil
        nextOffset = 0
        reachedEnd = false
        return begin(offset: 0)
    }

    /// Loads the first page again with the same filters, keeping the rows on
    /// screen until it answers (pull to refresh). Without rows it is `reload`.
    public mutating func refresh() -> Request {
        guard !items.isEmpty else { return reload(filters) }
        refreshError = nil
        moreError = nil
        return begin(offset: 0)
    }

    /// The request was cancelled (the screen went away or a newer search
    /// started): no error is shown, and `needsLoad` says whether to ask again.
    public mutating func cancel(_ request: Request) {
        guard request.token == token else { return }
        isLoading = false
    }

    /// The next page, or `nil` while a request runs or when nothing is left.
    public mutating func loadMore() -> Request? {
        guard hasMore, !isLoading else { return nil }
        moreError = nil
        return begin(offset: nextOffset)
    }

    private mutating func begin(offset: Int) -> Request {
        token += 1
        isLoading = true
        return Request(token: token, filters: filters, offset: offset)
    }

    /// Adds an answered page. Novels already shown (the list moved between
    /// requests) are skipped.
    public mutating func receive(_ page: NovelPage, for request: Request) {
        guard request.token == token else { return }
        isLoading = false
        loadedFirstPage = true
        error = nil
        moreError = nil
        refreshError = nil
        // A first page (also a refresh) replaces the rows.
        if request.offset == 0 {
            items = []
            reachedEnd = false
        }
        let known = Set(items.map(\.id))
        items.append(contentsOf: page.items.filter { !known.contains($0.id) })
        total = max(page.total, items.count)
        nextOffset = request.offset + page.items.count
        // An empty page ends the list even if `total` says otherwise.
        if page.items.isEmpty { reachedEnd = true }
    }

    /// What to do after a failed request.
    public enum FailureOutcome: Equatable, Sendable {
        /// Show the error.
        case show
        /// The service rejected a filter: load again with these filters.
        case retry(CatalogFilters)
        /// An answer to an outdated request; nothing changes.
        case ignored
    }

    public mutating func fail(_ failure: CatalogRequestError, for request: Request) -> FailureOutcome {
        guard request.token == token else { return .ignored }
        isLoading = false
        if failure.error.statusCode == 400 {
            if failure.field == "genre", !filters.genre.isEmpty {
                var next = filters
                next.genre = ""
                return .retry(next)
            }
            if failure.field == "offset", request.offset > 0 {
                // Past the range the service pages through: the list ends here.
                reachedEnd = true
                return .ignored
            }
        }
        if request.offset == 0, !items.isEmpty {
            refreshError = ContentError(failure.error)
        } else if request.offset == 0 {
            error = ContentError(failure.error)
        } else {
            moreError = ContentError(failure.error)
        }
        return .show
    }
}

/// A failed `GET /novels`, with the request field a `400 validation_error` names.
public struct CatalogRequestError: Error, Equatable, Sendable {
    public let error: APIError
    public let field: String?

    public init(_ error: APIError, field: String? = nil) {
        self.error = error
        self.field = field
    }
}
