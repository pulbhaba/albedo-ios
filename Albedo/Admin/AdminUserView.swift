import AlbedoKit
import Observation
import SwiftUI

/// One account's state; the rules live in `UserDetailState`. Changes are not
/// tied to the screen, so leaving never cancels one the service may already
/// have applied.
@MainActor
@Observable
final class AdminUserModel {
    private(set) var state: UserDetailState
    private let service: AdminService?
    /// The service confirmed a change (the Users list and the pending count follow).
    private let changed: @MainActor (AdminUser, UserChange) -> Void

    init(
        username: String,
        signedIn: String?,
        service: AdminService?,
        changed: @escaping @MainActor (AdminUser, UserChange) -> Void = { _, _ in }
    ) {
        state = UserDetailState(username: username, signedIn: signedIn)
        self.service = service
        self.changed = changed
    }

    /// Loads the account; an answer that may predate a confirmed change is loaded again.
    func load() async {
        guard let service else { return }
        for _ in 0..<3 {
            let request = state.load()
            do throws(APIError) {
                let user = try await service.user(state.username)
                guard !Task.isCancelled else { return state.cancel(request) }
                if state.receive(user, for: request) != .loadAgain { return }
            } catch {
                if Task.isCancelled {
                    state.cancel(request)
                } else {
                    state.fail(error, for: request)
                }
                return
            }
        }
    }

    /// A switch was flipped: confirmed changes ask first, the rest are sent at once.
    func request(_ change: UserChange) {
        if case .send(let change) = state.request(change) { send(change) }
    }

    func confirm() {
        if let change = state.confirm() { send(change) }
    }

    func dismissConfirm() {
        state.dismissConfirm()
    }

    func dismissRefreshError() {
        state.dismissRefreshError()
    }

    private func send(_ change: UserChange) {
        guard let service else { return }
        let username = state.username
        Task {
            do throws(APIError) {
                let user = try await service.apply(change, to: username)
                state.succeeded(change, user: user)
                changed(user, change)
            } catch {
                if error == .signedOut {
                    state.cancelled(change)
                } else {
                    let mayHaveApplied = state.failed(change, error: error)
                    AccessibilityNotification.Announcement(String(localized: "The change could not be saved.")).post()
                    // The service may have applied it: show what it has.
                    if mayHaveApplied { await load() }
                }
            }
        }
    }
}

/// An account for administrators: a switch per role and Account enabled,
/// each showing what the service has.
struct AdminUserView: View {
    let model: AppModel
    @State private var account: AdminUserModel

    init(model: AppModel, username: String) {
        self.model = model
        _account = State(initialValue: AdminUserModel(
            username: username, signedIn: model.session?.username, service: model.admin
        ) { [weak model] user, change in
            model?.adminUserChanged(user, change: change)
        })
    }

    private var state: UserDetailState { account.state }

    var body: some View {
        ScrollViewReader { proxy in
            page
                // A refused change may be below the fold: bring its reason into view.
                .onChange(of: state.changeError) { _, error in
                    guard error != nil else { return }
                    withAnimation { proxy.scrollTo(AdminSwitch.errorAnchor, anchor: .center) }
                }
        }
    }

    private var page: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                switch state.phase {
                case .loading:
                    LoadingStateView(label: String(localized: "Loading account…"))
                case .error(.notFound):
                    EmptyStateView(
                        systemImage: "person.crop.circle.badge.questionmark",
                        title: String(localized: "Account not found"),
                        message: String(localized: "No account is named \(state.username).")
                    )
                    .accessibilityIdentifier("admin.user.notFound")
                case .error(let error):
                    ErrorStateView(
                        title: String(localized: "Could not load this account"),
                        error: error,
                        message: error.adminMessage
                    ) {
                        Task { await account.load() }
                    }
                    .accessibilityIdentifier("admin.user.error")
                case .ready:
                    if let user = state.user { content(user) }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
        }
        .background(Color.Theme.background)
        .navigationTitle(Text(verbatim: state.username))
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await account.load() }
        .task {
            await account.load()
            #if DEBUG
            account.applyFixture()
            #endif
        }
        .alert(confirmTitle, isPresented: confirmShown, presenting: state.confirming) { change in
            Button(confirmAction(change), role: .destructive) { account.confirm() }
                .accessibilityIdentifier("admin.user.confirm")
            Button("Cancel", role: .cancel) { account.dismissConfirm() }
        } message: { change in
            Text(verbatim: confirmMessage(change))
        }
    }

    @ViewBuilder
    private func content(_ user: AdminUser) -> some View {
        if let error = state.refreshError {
            NoticeView(tone: .warning, title: String(localized: "Could not refresh this account"),
                       message: error.adminMessage)
        }
        if state.isOwnAccount {
            NoticeView(
                tone: .warning,
                title: String(localized: "This is your account"),
                message: String(localized: """
                    Removing your administrator role or disabling your account locks you out of \
                    administration once your session refreshes. The last enabled administrator cannot do either.
                    """)
            )
            .accessibilityIdentifier("admin.user.own")
        }
        AdminUserHeader(user: user)
        Text("""
            Changes apply when this person next signs in or their session refreshes. \
            Until then, their current session keeps its old roles and access.
            """)
            .font(.footnote)
            .foregroundStyle(Color.Theme.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
        rolesCard(user)
        enabledCard(user)
        AdminUserDetails(user: user)
    }

    private func rolesCard(_ user: AdminUser) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 4) {
                Text("Roles")
                    .font(.headline)
                    .foregroundStyle(Color.Theme.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Text("Each role is separate; none includes another.")
                    .font(.footnote)
                    .foregroundStyle(Color.Theme.textSecondary)
            }
            ForEach(Role.allCases, id: \.self) { role in
                AdminSwitch(
                    title: role.label,
                    detail: role.grants,
                    accessibilityLabel: String(localized: "\(role.label) role for \(user.username)"),
                    identifier: "admin.user.role.\(role.rawValue)",
                    isOn: user.has(role),
                    change: .role(role, granted: !user.has(role)),
                    state: state
                ) { account.request($0) }
            }
        }
    }

    private func enabledCard(_ user: AdminUser) -> some View {
        Card {
            AdminSwitch(
                title: String(localized: "Account enabled"),
                detail: String(localized: "A disabled account cannot sign in or refresh its session."),
                accessibilityLabel: String(localized: "Account enabled for \(user.username)"),
                identifier: "admin.user.enabled",
                isOn: user.enabled,
                change: .enabled(!user.enabled),
                state: state
            ) { account.request($0) }
            if user.locked {
                Text("Sign-in is temporarily locked after repeated failed attempts.")
                    .font(.footnote)
                    .foregroundStyle(Color.Theme.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: Confirmation

    private var confirmShown: Binding<Bool> {
        Binding {
            account.state.confirming != nil
        } set: { shown in
            if !shown { account.dismissConfirm() }
        }
    }

    private var confirmTitle: Text {
        switch state.confirming {
        case .enabled?: Text("Disable this account?")
        default: Text("Remove administrator access?")
        }
    }

    private func confirmAction(_ change: UserChange) -> String {
        if case .enabled = change { return String(localized: "Disable account") }
        return String(localized: "Remove administrator")
    }

    private func confirmMessage(_ change: UserChange) -> String {
        if case .enabled = change {
            return String(localized: """
                \(state.username) will not be able to sign in. Their current session ends when it next refreshes.
                """)
        }
        return String(localized: """
            \(state.username) will no longer be able to manage accounts or writer requests \
            after their session refreshes.
            """)
    }
}

/// A role or Account enabled: the switch shows the service's value only and
/// waits while any change is saving; a refused change shows its reason below.
private struct AdminSwitch: View {
    let title: String
    let detail: String
    let accessibilityLabel: String
    let identifier: String
    let isOn: Bool
    /// The change flipping the switch asks for.
    let change: UserChange
    let state: UserDetailState
    let request: (UserChange) -> Void

    static let errorAnchor = "admin.user.changeError"

    private var isSaving: Bool {
        state.saving == change
    }

    private var error: ContentError? {
        guard let failure = state.changeError, failure.change.kind == change.kind else { return nil }
        return failure.error
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: Binding { isOn } set: { _ in request(change) }) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.Theme.textPrimary)
                    Text(verbatim: detail)
                        .font(.footnote)
                        .foregroundStyle(Color.Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .tint(Color.Theme.success)
            .disabled(!state.isIdle)
            .accessibilityLabel(Text(verbatim: accessibilityLabel))
            .accessibilityHint(Text(verbatim: detail))
            .accessibilityIdentifier(identifier)
            if isSaving {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Saving…")
                        .font(.footnote)
                        .foregroundStyle(Color.Theme.textSecondary)
                }
                .accessibilityElement(children: .combine)
            }
            if let error {
                NoticeView(
                    tone: .error,
                    title: String(localized: "The change could not be saved."),
                    message: AdminRules.isLastAdmin(error)
                        ? String(localized: """
                            The last enabled administrator cannot lose administrator access or be disabled.
                            """)
                        : error.adminMessage
                )
                .id(Self.errorAnchor)
                .accessibilityIdentifier("\(identifier).error")
            }
        }
    }
}

extension UserChange {
    /// The control a change belongs to, whichever way it goes.
    var kind: String {
        switch self {
        case .role(let role, _): role.rawValue
        case .enabled: "enabled"
        }
    }
}

/// The username, name and status badges.
private struct AdminUserHeader: View {
    let user: AdminUser

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: user.username)
                .font(.title2.weight(.semibold))
                .foregroundStyle(Color.Theme.textPrimary)
                .accessibilityAddTraits(.isHeader)
            if let name = user.name {
                Text(verbatim: name)
                    .font(.subheadline)
                    .foregroundStyle(Color.Theme.textSecondary)
            }
            HStack(spacing: 6) {
                BadgeView(
                    text: user.enabled ? String(localized: "Enabled") : String(localized: "Disabled"),
                    color: user.enabled ? Color.Theme.success : Color.Theme.error
                )
                if user.locked {
                    BadgeView(text: String(localized: "Locked"), color: Color.Theme.warning)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Email, names and times.
private struct AdminUserDetails: View {
    let user: AdminUser

    var body: some View {
        Card {
            Text("Details")
                .font(.headline)
                .foregroundStyle(Color.Theme.textPrimary)
                .accessibilityAddTraits(.isHeader)
            AdminDetailRow(label: String(localized: "Email"), value: user.emailAddress ?? "—")
            AdminDetailRow(label: String(localized: "Pen name"), value: user.displayName ?? "—")
            AdminDetailRow(label: String(localized: "Name"), value: user.fullName ?? "—")
            AdminDetailRow(label: String(localized: "Created"), value: AdminFormat.dateTime(user.createdTime) ?? "—")
            AdminDetailRow(
                label: String(localized: "Last updated"),
                value: AdminFormat.dateTime(user.lastUpdatedTime) ?? "—"
            )
        }
    }
}
