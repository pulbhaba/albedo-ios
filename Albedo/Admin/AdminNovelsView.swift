import AlbedoKit
import Observation
import SwiftUI

/// The moderated novel list's state; the rules live in `AdminListState`.
@MainActor
@Observable
final class AdminNovelsModel {
    private(set) var list = AdminListState<ModeratedNovel, NovelFilters>(filters: NovelFilters())
    /// The text in the search field; applied after a short pause.
    var searchText = ""
    private let service: ModerationService?
    private var started = false
    /// The confirmed novel changes already shown.
    private var seenChanges = 0

    init(service: ModerationService?) {
        self.service = service
    }

    var filters: NovelFilters { list.filters }

    /// The first load. Coming back from a novel shows what its screen
    /// confirmed (taken down, restored), keeping every loaded page and the
    /// scroll position; only pull to refresh loads the pages again.
    func appeared(_ changes: ConfirmedChanges<ModeratedNovel>) async {
        started = true
        apply(changes)
        if list.needsLoad { await send(list.reload(list.filters)) }
    }

    func apply(_ changes: ConfirmedChanges<ModeratedNovel>) {
        // A novel that no longer matches the state filter leaves the list.
        list.apply(changes.since(seenChanges)) { [state = list.filters.state] novel in
            state.map { $0 == novel.moderation.state } ?? true
        }
        seenChanges = changes.revision
    }

    func searchChanged() async {
        let text = searchText
        guard AdminRules.trimmed(text) != list.filters.searchText else {
            if list.needsLoad, started { await send(list.reload(list.filters)) }
            return
        }
        try? await Task.sleep(nanoseconds: 400_000_000)
        guard !Task.isCancelled else { return }
        await apply { $0.query = text }
    }

    func apply(_ change: (inout NovelFilters) -> Void) async {
        var next = list.filters
        change(&next)
        guard let request = list.setFilters(next) else { return }
        await send(request)
    }

    func clearFilters() async {
        searchText = ""
        guard let request = list.setFilters(NovelFilters()) else { return }
        await send(request)
    }

    func retry() async {
        await send(list.reload(list.filters))
    }

    func refresh() async {
        await send(list.refresh())
    }

    func loadMore() async {
        guard let request = list.loadMore() else { return }
        await send(request)
    }

    private func send(_ request: AdminListState<ModeratedNovel, NovelFilters>.Request) async {
        guard let service else { return }
        do throws(ModerationRequestError) {
            let page = try await service.novels(request.filters, page: request.page)
            guard !Task.isCancelled else { return list.cancel(request) }
            list.receive(page, for: request)
        } catch {
            if Task.isCancelled {
                list.cancel(request)
            } else {
                list.fail(error.error, for: request)
            }
        }
    }
}

/// Novels: every novel published at least once, searchable by title, author
/// or ID and filtered by moderation state.
struct AdminNovelsView: View {
    let model: AppModel
    @State private var novels: AdminNovelsModel

    init(model: AppModel) {
        self.model = model
        _novels = State(initialValue: AdminNovelsModel(service: model.moderation))
    }

    var body: some View {
        @Bindable var novels = novels
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                Text("Every novel that has been published. Open one to read its chapters, take it down, or restore it.")
                    .font(.app(.subheadline))
                    .foregroundStyle(Color.Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                filterBar
                content
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
        }
        .background(Color.Theme.background)
        .navigationTitle(Text("Novels"))
        .scrollDismissesKeyboard(.immediately)
        .searchable(
            text: $novels.searchText,
            placement: .navigationBarDrawer(displayMode: .always),
            prompt: Text("Search by title or author, or enter a novel or author ID")
        )
        .onSubmit(of: .search) {
            Task { await novels.apply { $0.query = novels.searchText } }
        }
        .task(id: novels.searchText) { await novels.searchChanged() }
        .task { await novels.appeared(model.confirmedNovels) }
        .refreshable { await novels.refresh() }
    }

    private var filterBar: some View {
        HStack(spacing: 8) {
            AdminFilterMenu(
                title: novels.filters.state?.label ?? String(localized: "All states"),
                active: novels.filters.state != nil,
                identifier: "admin.novels.state"
            ) {
                Picker(selection: Binding { novels.filters.state } set: { state in
                    Task { await novels.apply { $0.state = state } }
                }) {
                    Text("All states").tag(NovelModeration.State?.none)
                    ForEach(NovelModeration.State.allCases, id: \.self) { state in
                        Text(verbatim: state.label).tag(NovelModeration.State?.some(state))
                    }
                } label: {
                    Text("Status")
                }
            }
            if novels.filters.isFiltered {
                Button("Clear filters") { Task { await novels.clearFilters() } }
                    .font(.app(.subheadline))
                    .foregroundStyle(Color.Theme.link)
                    .accessibilityIdentifier("admin.novels.clear")
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder private var content: some View {
        switch novels.list.phase {
        case .loading:
            LoadingStateView(label: String(localized: "Loading novels…"))
        case .error(let error):
            ErrorStateView(title: String(localized: "Could not load novels"), error: error) {
                Task { await novels.retry() }
            }
            .accessibilityIdentifier("admin.novels.error")
        case .empty:
            emptyState
        case .ready:
            if let error = novels.list.refreshError {
                NoticeView(tone: .warning, title: String(localized: "Could not refresh the novels"),
                           message: error.adminMessage)
            }
            Text(verbatim: AdminFormat.showing(novels.list.items.count, of: novels.list.total))
                .font(.app(.caption))
                .foregroundStyle(Color.Theme.textSecondary)
            ForEach(novels.list.items) { novel in
                ModeratedNovelRow(novel: novel)
                    .onAppear {
                        if novel.id == novels.list.items.last?.id {
                            Task { await novels.loadMore() }
                        }
                    }
            }
            AdminListFooter(
                isLoading: novels.list.isLoadingMore,
                error: novels.list.moreError,
                hasMore: novels.list.hasMore
            ) {
                Task { await novels.loadMore() }
            }
        }
    }

    @ViewBuilder private var emptyState: some View {
        if novels.filters.isFiltered {
            EmptyStateView(
                systemImage: "magnifyingglass",
                title: String(localized: "No novels match these filters"),
                message: String(localized: "Try other search text, or clear the filters.")
            ) {
                Button("Clear filters") { Task { await novels.clearFilters() } }
                    .buttonStyle(PrimaryButtonStyle())
                    .fixedSize()
            }
            .accessibilityIdentifier("admin.novels.noMatch")
        } else {
            EmptyStateView(
                systemImage: "books.vertical",
                title: String(localized: "No published novels yet"),
                message: String(localized: "Novels appear here once their first chapter is published. Drafts never do.")
            )
            .accessibilityIdentifier("admin.novels.empty")
        }
    }
}

/// A novel in the list: title, author, moderation state and counts.
private struct ModeratedNovelRow: View {
    let novel: ModeratedNovel

    var body: some View {
        NavigationLink(value: AdminRoute.novel(id: novel.id)) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(verbatim: novel.novel.title)
                        .font(.app(.headline))
                        .foregroundStyle(Color.Theme.textPrimary)
                        .multilineTextAlignment(.leading)
                    if let author = novel.author {
                        Text(verbatim: String(localized: "by \(author)", locale: .app))
                            .font(.app(.subheadline))
                            .foregroundStyle(Color.Theme.textSecondary)
                    }
                    BadgeView(text: novel.moderation.state.label, color: novel.moderation.state.color)
                    Text(verbatim: ModerationFormat.counts(chapters: novel.novel.publishedChapterCount,
                                                           favorites: novel.novel.favoriteCount))
                        .font(.app(.caption))
                        .foregroundStyle(Color.Theme.textSecondary)
                    if let updated = NovelFormat.updated(novel.updatedAt) {
                        Text(verbatim: updated)
                            .font(.app(.caption))
                            .foregroundStyle(Color.Theme.textSecondary)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.app(.footnote, weight: .semibold))
                    .foregroundStyle(Color.Theme.textSecondary)
                    .padding(.top, 4)
                    .accessibilityHidden(true)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.Theme.surface, in: RoundedRectangle(cornerRadius: ThemeTokens.cornerRadius))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint(Text(verbatim: String(localized: "Open \(novel.novel.title)", locale: .app)))
        .accessibilityIdentifier("admin.novel.\(novel.id)")
    }
}
