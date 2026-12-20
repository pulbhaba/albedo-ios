import Foundation

/// A searchable, paged administration list (users, moderated novels).
///
/// - Only the first load for a set of filters shows the loading and error
///   states; a refresh keeps the rows and reports a failure as a notice.
/// - Every request carries a token: answers to an older request (other
///   filters, a newer refresh) are dropped.
/// - Load more appends the next page, skipping items already shown; an
///   empty page means the total was out of date and stops offering more.
/// - Only a `204` or an explicit empty page is empty (the services read
///   bodies strictly). A cancelled request shows no error.
public struct AdminListState<Item, Filters>: Equatable, Sendable
where Item: Identifiable & Equatable & Sendable, Item.ID == String, Filters: Equatable & Sendable {
    public struct Request: Equatable, Sendable {
        let token: Int
        public let filters: Filters
        /// The 0-based page to ask for.
        public let page: Int
    }

    public private(set) var filters: Filters
    public private(set) var items: [Item] = []
    /// Matches on the server across all pages.
    public private(set) var total = 0
    /// The first page for these filters has answered.
    public private(set) var loaded = false
    /// A first load or a refresh is running.
    public private(set) var isLoading = false
    public private(set) var isLoadingMore = false
    /// Why the first load failed (nothing to show).
    public private(set) var error: ContentError?
    /// A refresh failed; the rows shown are the last ones loaded.
    public private(set) var refreshError: ContentError?
    /// The next page failed; shown under the rows with Try again.
    public private(set) var moreError: ContentError?

    private var pages = 0
    private var reachedEnd = false
    private var token = 0

    public init(filters: Filters) {
        self.filters = filters
    }

    public var phase: ListPhase {
        if !items.isEmpty { return .ready }
        // A refresh of an empty list keeps showing it as empty.
        if isLoading { return loaded ? .empty : .loading }
        if let error { return .error(error) }
        return loaded ? .empty : .loading
    }

    /// More matches than are shown, and the next page may be asked for.
    public var hasMore: Bool {
        loaded && !reachedEnd && items.count < total
    }

    /// Nothing is shown, loading or failed: the first page still has to be
    /// requested (for example after a cancelled request).
    public var needsLoad: Bool {
        !loaded && !isLoading && error == nil
    }

    /// Starts a new list for `filters`, or `nil` when they are the filters on
    /// screen and their list is loaded or loading.
    public mutating func setFilters(_ filters: Filters) -> Request? {
        if filters == self.filters, loaded || isLoading { return nil }
        return reload(filters)
    }

    /// Starts again from the first page with `filters` (also Try again).
    public mutating func reload(_ filters: Filters) -> Request {
        self.filters = filters
        items = []
        total = 0
        loaded = false
        error = nil
        refreshError = nil
        moreError = nil
        pages = 0
        reachedEnd = false
        return begin(page: 0)
    }

    /// Loads the first page again, keeping the rows until it answers. Without
    /// a loaded list it is `reload`.
    public mutating func refresh() -> Request {
        guard loaded else { return reload(filters) }
        refreshError = nil
        moreError = nil
        return begin(page: 0)
    }

    /// The next page, or `nil` while a request runs or when nothing is left.
    public mutating func loadMore() -> Request? {
        guard hasMore, !isLoading, !isLoadingMore else { return nil }
        moreError = nil
        token += 1
        isLoadingMore = true
        return Request(token: token, filters: filters, page: pages)
    }

    private mutating func begin(page: Int) -> Request {
        token += 1
        isLoading = true
        isLoadingMore = false
        return Request(token: token, filters: filters, page: page)
    }

    public mutating func receive(_ page: AdminPage<Item>, for request: Request) {
        guard request.token == token else { return }
        if request.page == 0 {
            isLoading = false
            loaded = true
            error = nil
            refreshError = nil
            var seen = Set<String>()
            items = page.items.filter { seen.insert($0.id).inserted }
            total = items.isEmpty ? 0 : max(page.total, items.count)
            pages = 1
            reachedEnd = items.isEmpty
        } else {
            isLoadingMore = false
            var seen = Set(items.map(\.id))
            items += page.items.filter { seen.insert($0.id).inserted }
            total = page.items.isEmpty ? items.count : max(page.total, items.count)
            pages += 1
            if page.items.isEmpty { reachedEnd = true }
        }
    }

    public mutating func fail(_ failure: APIError, for request: Request) {
        guard request.token == token else { return }
        let error = ContentError(failure)
        if request.page > 0 {
            isLoadingMore = false
            moreError = error
        } else {
            isLoading = false
            if loaded {
                refreshError = error
            } else {
                self.error = error
            }
        }
    }

    /// The request was cancelled (the screen went away or a newer search
    /// started): no error; `needsLoad` says whether to ask again.
    public mutating func cancel(_ request: Request) {
        guard request.token == token else { return }
        isLoading = false
        isLoadingMore = false
    }

    /// Shows a newer copy of an item (after a change on its own screen).
    public mutating func replace(_ item: Item) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[index] = item
    }

    public mutating func dismissRefreshError() {
        refreshError = nil
    }
}

/// A screen showing one item: loading, failed, or shown.
public enum DetailPhase: Equatable, Sendable {
    case loading
    case error(ContentError)
    case ready
}

/// What happened to a detail screen's load answer.
public enum LoadReceipt: Equatable, Sendable {
    /// The answer is on screen.
    case shown
    /// A newer load started: the answer is out of date and was ignored.
    case dropped
    /// The answer may predate a change the service has since confirmed: load again.
    case loadAgain
}

/// Items whose change a detail screen confirmed, so a list that stayed on
/// screen beneath it can show them without loading its pages again.
public struct ConfirmedChanges<Item>: Equatable, Sendable
where Item: Identifiable & Equatable & Sendable, Item.ID == String {
    private struct Entry: Equatable, Sendable {
        let revision: Int
        let item: Item
    }

    private var latest: [String: Entry] = [:]
    /// Grows with every recorded change.
    public private(set) var revision = 0

    public init() {}

    public mutating func record(_ item: Item) {
        revision += 1
        latest[item.id] = Entry(revision: revision, item: item)
    }

    /// The newest copy of every item changed after `revision`.
    public func since(_ revision: Int) -> [Item] {
        latest.values.filter { $0.revision > revision }.sorted { $0.revision < $1.revision }.map(\.item)
    }

    public mutating func removeAll() {
        latest = [:]
    }
}

extension AdminListState {
    /// Shows confirmed changes without a reload, keeping every loaded page.
    /// An item that no longer matches the filters (`keep` is false) leaves
    /// the list and the total.
    public mutating func apply(_ changed: [Item], keep: (Item) -> Bool = { _ in true }) {
        for item in changed {
            guard let index = items.firstIndex(where: { $0.id == item.id }) else { continue }
            if keep(item) {
                items[index] = item
            } else {
                items.remove(at: index)
                total = max(total - 1, items.count)
            }
        }
    }
}
