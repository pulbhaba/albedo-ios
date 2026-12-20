import AlbedoKit
import Observation
import SwiftUI

/// The catalog's state: filters, loaded pages and genres.
@MainActor
@Observable
final class CatalogModel {
    enum GenresState: Equatable {
        case loading
        case loaded
        /// The genre filter is hidden.
        case failed
    }

    private(set) var feed = CatalogFeed()
    private(set) var genres: [Genre] = []
    private(set) var genresState = GenresState.loading
    /// The text in the search field; applied after a short pause.
    var searchText = ""

    private let service: NovelsService?
    /// `start()` has run, so a search may reload a list whose request was cancelled.
    private var started = false
    private var genresRequested = false

    init(service: NovelsService?, filters: CatalogFilters = CatalogFilters()) {
        self.service = service
        feed = CatalogFeed(filters: filters)
        searchText = filters.query
    }

    var filters: CatalogFilters { feed.filters }

    /// Loads the genres and the first page, unless they are already there.
    /// A load that was cancelled (the tab went away) runs again here.
    func start() async {
        started = true
        async let genres: Void = loadGenres()
        if feed.needsLoad {
            await reload(feed.filters)
        }
        await genres
    }

    func apply(_ change: (inout CatalogFilters) -> Void) async {
        var next = feed.filters
        change(&next)
        guard next != feed.filters else { return }
        await reload(next)
    }

    /// Applies the search field after the user stops typing.
    func searchChanged() async {
        let text = searchText
        guard text.trimmingCharacters(in: .whitespacesAndNewlines) != feed.filters.searchText else {
            // Typing went back to the applied search while its request was cancelled.
            if feed.needsLoad, started { await reload(feed.filters) }
            return
        }
        try? await Task.sleep(nanoseconds: 400_000_000)
        guard !Task.isCancelled else { return }
        await apply { $0.query = text }
    }

    func clearFilters() async {
        searchText = ""
        await reload(feed.filters.cleared)
    }

    func retry() async {
        await reload(feed.filters)
    }

    /// Pull to refresh: the rows stay until the first page answers.
    func refresh() async {
        await send(feed.refresh())
    }

    func reload(_ filters: CatalogFilters) async {
        let request = feed.reload(filters)
        await send(request)
    }

    func loadMore() async {
        guard let request = feed.loadMore() else { return }
        await send(request)
    }

    /// Whether the genre menu shows: hidden when genres fail to load, and when
    /// there are none (unless a genre filter is applied, so it can be cleared).
    var showsGenreFilter: Bool {
        genresState != .failed && (!genres.isEmpty || genresState == .loading || !feed.filters.genre.isEmpty)
    }

    private func send(_ request: CatalogFeed.Request) async {
        guard let service else { return }
        do {
            let page = try await service.novels(request.filters, offset: request.offset)
            feed.receive(page, for: request)
        } catch {
            // A keystroke or leaving the screen cancelled the request: not a network error.
            if Task.isCancelled {
                feed.cancel(request)
                return
            }
            if case .retry(let filters) = feed.fail(error, for: request) {
                await reload(filters)
            }
        }
    }

    private func loadGenres() async {
        guard let service, !genresRequested else { return }
        genresRequested = true
        do {
            genres = try await service.genres()
            genresState = .loaded
        } catch {
            if Task.isCancelled {
                genresRequested = false
            } else {
                genresState = .failed
            }
        }
    }
}

/// Novels: search, filter and page through published novels.
struct CatalogView: View {
    let model: AppModel
    @State private var catalog: CatalogModel

    init(model: AppModel) {
        self.model = model
        _catalog = State(initialValue: CatalogModel(service: model.novels, filters: model.initialCatalogFilters))
    }

    var body: some View {
        @Bindable var catalog = catalog
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                filterBar
                content
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.immediately)
        .searchable(
            text: $catalog.searchText,
            placement: .navigationBarDrawer(displayMode: .always),
            prompt: Text("Search titles, authors and tags")
        )
        .onSubmit(of: .search) {
            Task { await catalog.apply { $0.query = catalog.searchText } }
        }
        .task(id: catalog.searchText) { await catalog.searchChanged() }
        .task { await catalog.start() }
        .refreshable { await catalog.refresh() }
        .navigationDestination(for: NovelsRoute.self) { route in
            switch route {
            case .novel(let id):
                NovelPageView(model: model, novelId: id)
            case .chapter(let novelId, let chapterId):
                ReaderView(model: model, novelId: novelId, chapterId: chapterId)
            }
        }
    }

    // MARK: Filters

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if catalog.showsGenreFilter {
                    filterMenu(
                        title: catalog.filters.genre.isEmpty
                            ? String(localized: "All genres")
                            : Genre.name(for: catalog.filters.genre, in: catalog.genres),
                        active: !catalog.filters.genre.isEmpty,
                        identifier: "catalog.genre"
                    ) {
                        Picker(selection: binding(\.genre)) {
                            Text("All genres").tag("")
                            ForEach(catalog.genres) { genre in
                                Text(verbatim: genre.name).tag(genre.slug)
                            }
                        } label: {
                            Text("Genre")
                        }
                    }
                }
                filterMenu(
                    title: catalog.filters.status?.label ?? String(localized: "Any status"),
                    active: catalog.filters.status != nil,
                    identifier: "catalog.status"
                ) {
                    Picker(selection: binding(\.status)) {
                        Text("Any status").tag(CompletionStatus?.none)
                        ForEach(CompletionStatus.allCases, id: \.self) { status in
                            Text(verbatim: status.label).tag(CompletionStatus?.some(status))
                        }
                    } label: {
                        Text("Status")
                    }
                }
                filterMenu(title: catalog.filters.sort.label, active: false, identifier: "catalog.sort") {
                    Picker(selection: binding(\.sort)) {
                        ForEach(CatalogSort.allCases, id: \.self) { sort in
                            Text(verbatim: sort.label).tag(sort)
                        }
                    } label: {
                        Text("Sort")
                    }
                }
                if catalog.filters.isFiltered {
                    Button("Clear filters") { Task { await catalog.clearFilters() } }
                        .font(.subheadline)
                        .foregroundStyle(Color.Theme.link)
                        .accessibilityIdentifier("catalog.clear")
                }
            }
            .padding(.vertical, 8)
        }
    }

    private func filterMenu(
        title: String,
        active: Bool,
        identifier: String,
        @ViewBuilder content: () -> some View
    ) -> some View {
        Menu {
            content()
        } label: {
            HStack(spacing: 4) {
                Text(verbatim: title).lineLimit(1)
                Image(systemName: "chevron.down").font(.caption2.weight(.semibold))
            }
            .font(.subheadline.weight(.medium))
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .foregroundStyle(active ? Color.Theme.textPrimary : Color.Theme.textSecondary)
            .background(active ? Color.Theme.primary.opacity(0.25) : Color.Theme.surface, in: Capsule())
            .overlay(Capsule().stroke(active ? Color.Theme.primary : Color.Theme.border, lineWidth: 1))
        }
        .accessibilityIdentifier(identifier)
    }

    private func binding<Value: Equatable>(_ keyPath: WritableKeyPath<CatalogFilters, Value>) -> Binding<Value> {
        Binding {
            catalog.filters[keyPath: keyPath]
        } set: { value in
            Task { await catalog.apply { $0[keyPath: keyPath] = value } }
        }
    }

    // MARK: Results

    @ViewBuilder private var content: some View {
        switch catalog.feed.phase {
        case .loading:
            LoadingStateView(label: String(localized: "Loading novels…"))
        case .error(let error):
            ErrorStateView(title: String(localized: "Unable to load novels"), error: error) {
                Task { await catalog.retry() }
            }
            .accessibilityIdentifier("catalog.error")
        case .empty:
            emptyState
        case .ready:
            if let error = catalog.feed.refreshError {
                NoticeView(
                    tone: .warning,
                    title: String(localized: "Could not refresh the list"),
                    message: error.message
                )
            }
            ForEach(catalog.feed.items) { novel in
                NavigationLink(value: NovelsRoute.novel(id: novel.id)) {
                    NovelCardView(
                        novel: novel,
                        genres: catalog.genres,
                        novelsBaseURL: model.configuration?.novelsBaseURL
                    )
                }
                .buttonStyle(.plain)
                .onAppear {
                    if novel.id == catalog.feed.items.last?.id {
                        Task { await catalog.loadMore() }
                    }
                }
            }
            footer
        }
    }

    @ViewBuilder private var emptyState: some View {
        if catalog.filters.isFiltered {
            EmptyStateView(
                systemImage: "magnifyingglass",
                title: String(localized: "No novels match"),
                message: String(localized: "Try other search text, another genre or status, or clear the filters.")
            ) {
                Button("Clear filters") { Task { await catalog.clearFilters() } }
                    .buttonStyle(PrimaryButtonStyle())
                    .fixedSize()
            }
            .accessibilityIdentifier("catalog.noMatch")
        } else {
            EmptyStateView(
                systemImage: "books.vertical",
                title: String(localized: "No novels yet"),
                message: String(localized: """
                    Published novels appear here as soon as writers release their first chapter.
                    """)
            )
            .accessibilityIdentifier("catalog.empty")
        }
    }

    @ViewBuilder private var footer: some View {
        if let error = catalog.feed.moreError {
            VStack(spacing: 8) {
                Text(verbatim: error.message)
                    .font(.footnote)
                    .foregroundStyle(Color.Theme.error)
                    .multilineTextAlignment(.center)
                Button("Load more") { Task { await catalog.loadMore() } }
                    .foregroundStyle(Color.Theme.link)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
        } else if catalog.feed.hasMore {
            ProgressView()
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .task { await catalog.loadMore() }
        } else {
            Text("You have reached the end of the list.")
                .font(.footnote)
                .foregroundStyle(Color.Theme.textSecondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
        }
    }
}
