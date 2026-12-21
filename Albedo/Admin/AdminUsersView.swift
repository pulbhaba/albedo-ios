import AlbedoKit
import Observation
import SwiftUI

/// The user list's state; the rules live in `AdminListState`.
@MainActor
@Observable
final class AdminUsersModel {
    private(set) var list = AdminListState<AdminUser, UserFilters>(filters: UserFilters())
    /// The text in the search field; applied after a short pause.
    var searchText = ""
    private let service: AdminService?
    private var started = false
    /// The confirmed account changes already shown.
    private var seenChanges = 0

    init(service: AdminService?) {
        self.service = service
    }

    var filters: UserFilters { list.filters }

    /// The first load. Coming back from an account shows the changes its
    /// screen confirmed, keeping every loaded page and the scroll position;
    /// only pull to refresh loads the pages again.
    func appeared(_ changes: ConfirmedChanges<AdminUser>) async {
        started = true
        apply(changes)
        if list.needsLoad { await send(list.reload(list.filters)) }
    }

    func apply(_ changes: ConfirmedChanges<AdminUser>) {
        list.apply(changes.since(seenChanges)) { [filters = list.filters] user in
            // An account that no longer matches the role or enabled filter leaves the list.
            (filters.role.map(user.has) ?? true) && (filters.enabled.map { $0 == user.enabled } ?? true)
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

    func apply(_ change: (inout UserFilters) -> Void) async {
        var next = list.filters
        change(&next)
        guard let request = list.setFilters(next) else { return }
        await send(request)
    }

    func clearFilters() async {
        searchText = ""
        guard let request = list.setFilters(UserFilters()) else { return }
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

    private func send(_ request: AdminListState<AdminUser, UserFilters>.Request) async {
        guard let service else { return }
        do throws(APIError) {
            let page = try await service.users(request.filters, page: request.page)
            guard !Task.isCancelled else { return list.cancel(request) }
            list.receive(page, for: request)
        } catch {
            // Typing, leaving the screen or a newer request cancelled it: not a failure.
            if Task.isCancelled {
                list.cancel(request)
            } else {
                list.fail(error, for: request)
            }
        }
    }
}

/// Users: search, filter and page through accounts; each opens its roles.
struct AdminUsersView: View {
    let model: AppModel
    @State private var users: AdminUsersModel

    init(model: AppModel) {
        self.model = model
        _users = State(initialValue: AdminUsersModel(service: model.admin))
    }

    var body: some View {
        @Bindable var users = users
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                Text("Find accounts, see their roles, and open an account to change its roles or disable it.")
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
        .navigationTitle(Text("Users"))
        .scrollDismissesKeyboard(.immediately)
        .searchable(
            text: $users.searchText,
            placement: .navigationBarDrawer(displayMode: .always),
            prompt: Text("Search by username, name, or email")
        )
        .onSubmit(of: .search) {
            Task { await users.apply { $0.query = users.searchText } }
        }
        .task(id: users.searchText) { await users.searchChanged() }
        .task { await users.appeared(model.confirmedUsers) }
        .refreshable { await users.refresh() }
    }

    // MARK: Filters

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                AdminFilterMenu(
                    title: users.filters.role?.label ?? String(localized: "All roles"),
                    active: users.filters.role != nil,
                    identifier: "admin.users.role"
                ) {
                    Picker(selection: binding(\.role)) {
                        Text("All roles").tag(Role?.none)
                        ForEach(Role.allCases, id: \.self) { role in
                            Text(verbatim: role.label).tag(Role?.some(role))
                        }
                    } label: {
                        Text("Role")
                    }
                }
                AdminFilterMenu(
                    title: enabledLabel(users.filters.enabled),
                    active: users.filters.enabled != nil,
                    identifier: "admin.users.enabled"
                ) {
                    Picker(selection: binding(\.enabled)) {
                        ForEach([Bool?.none, true, false], id: \.self) { value in
                            Text(verbatim: enabledLabel(value)).tag(value)
                        }
                    } label: {
                        Text("Account enabled")
                    }
                }
                if users.filters.isFiltered {
                    Button("Clear filters") { Task { await users.clearFilters() } }
                        .font(.app(.subheadline))
                        .foregroundStyle(Color.Theme.link)
                        .accessibilityIdentifier("admin.users.clear")
                }
            }
            .padding(.vertical, 4)
        }
    }

    private func enabledLabel(_ value: Bool?) -> String {
        switch value {
        case nil: String(localized: "Enabled and disabled")
        case true?: String(localized: "Enabled only")
        case false?: String(localized: "Disabled only")
        }
    }

    private func binding<Value: Equatable>(_ keyPath: WritableKeyPath<UserFilters, Value>) -> Binding<Value> {
        Binding {
            users.filters[keyPath: keyPath]
        } set: { value in
            Task { await users.apply { $0[keyPath: keyPath] = value } }
        }
    }

    // MARK: Results

    @ViewBuilder private var content: some View {
        switch users.list.phase {
        case .loading:
            LoadingStateView(label: String(localized: "Loading users…"))
                .accessibilityIdentifier("admin.users.loading")
        case .error(let error):
            ErrorStateView(
                title: String(localized: "Could not load users"), error: error, message: error.adminMessage
            ) {
                Task { await users.retry() }
            }
            .accessibilityIdentifier("admin.users.error")
        case .empty:
            emptyState
        case .ready:
            if let error = users.list.refreshError {
                NoticeView(tone: .warning, title: String(localized: "Could not refresh the users"),
                           message: error.adminMessage)
                    .accessibilityIdentifier("admin.users.refreshError")
            }
            Text(verbatim: AdminFormat.showing(users.list.items.count, of: users.list.total))
                .font(.app(.caption))
                .foregroundStyle(Color.Theme.textSecondary)
            ForEach(users.list.items) { user in
                AdminUserRow(user: user)
                    .onAppear {
                        if user.id == users.list.items.last?.id {
                            Task { await users.loadMore() }
                        }
                    }
            }
            AdminListFooter(
                isLoading: users.list.isLoadingMore,
                error: users.list.moreError,
                hasMore: users.list.hasMore
            ) {
                Task { await users.loadMore() }
            }
        }
    }

    @ViewBuilder private var emptyState: some View {
        if users.filters.isFiltered {
            EmptyStateView(
                systemImage: "magnifyingglass",
                title: String(localized: "No users match these filters"),
                message: String(localized: "Try other search text, or clear the filters.")
            ) {
                Button("Clear filters") { Task { await users.clearFilters() } }
                    .buttonStyle(PrimaryButtonStyle())
                    .fixedSize()
            }
            .accessibilityIdentifier("admin.users.noMatch")
        } else {
            EmptyStateView(
                systemImage: "person.2",
                title: String(localized: "No users yet"),
                message: String(localized: "Accounts appear here once people sign up.")
            )
            .accessibilityIdentifier("admin.users.empty")
        }
    }
}

/// An account in the list: username, name, roles and whether it is enabled.
private struct AdminUserRow: View {
    let user: AdminUser

    var body: some View {
        NavigationLink(value: AdminRoute.user(username: user.username)) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(verbatim: user.username)
                        .font(.app(.headline))
                        .foregroundStyle(Color.Theme.textPrimary)
                    if let name = user.name {
                        Text(verbatim: name)
                            .font(.app(.subheadline))
                            .foregroundStyle(Color.Theme.textSecondary)
                    }
                    RoleBadges(roles: user.knownRoles)
                    if !user.enabled || user.locked {
                        HStack(spacing: 6) {
                            if !user.enabled {
                                BadgeView(text: String(localized: "Disabled"), color: Color.Theme.error)
                            }
                            if user.locked {
                                BadgeView(text: String(localized: "Locked"), color: Color.Theme.warning)
                            }
                        }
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
        .accessibilityHint(Text(verbatim: String(localized: "Manage \(user.username)", locale: .app)))
        .accessibilityIdentifier("admin.user.\(user.username)")
    }
}
