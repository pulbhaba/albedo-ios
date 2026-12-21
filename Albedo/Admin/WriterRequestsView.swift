import AlbedoKit
import Observation
import SwiftUI

/// The writer request list's state; the rules live in `WriterRequestsState`.
/// Resolutions are not tied to the screen, so leaving never cancels one.
@MainActor
@Observable
final class WriterRequestsModel {
    private(set) var state = WriterRequestsState()
    private let service: AdminService?
    private let appModel: AppModel?

    init(service: AdminService?, appModel: AppModel? = nil) {
        self.service = service
        self.appModel = appModel
    }

    /// Loads the selected status; the rows stay until it answers.
    func load() async {
        await send(state.load())
    }

    func select(_ status: RoleRequest.Status) async {
        guard let request = state.select(status) else { return }
        await send(request)
    }

    private func send(_ first: WriterRequestsState.Request) async {
        guard let service else { return }
        var request = first
        for _ in 0..<3 {
            do throws(APIError) {
                let items = try await service.writerRequests(status: request.status)
                guard !Task.isCancelled else { return state.cancel(request) }
                switch state.receive(items, for: request) {
                case .shown:
                    if request.status == .pending { appModel?.pendingRequestsLoaded(state.items.count) }
                    return
                case .dropped:
                    return
                case .loadAgain:
                    request = state.load()
                }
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

    func startResolution(_ request: WriterRequest, approve: Bool) {
        state.startResolution(requestId: request.id, approve: approve)
    }

    func editReason(_ reason: String) {
        state.editReason(reason)
    }

    func cancelResolution() {
        state.cancelResolution()
    }

    func submitResolution() {
        guard let service, let submission = state.submitResolution() else { return }
        Task {
            do throws(APIError) {
                let answer = try await service.resolve(
                    requestId: submission.requestId, approve: submission.approve, reason: submission.reason
                )
                state.resolved(submission, answer: answer)
                announce()
            } catch {
                if error == .signedOut {
                    state.resolveCancelled(submission)
                    return
                }
                let reload = state.resolveFailed(submission, error: error)
                announce()
                if reload { await load() }
            }
            await appModel?.refreshPendingRequests()
        }
    }

    func dismissMessage() {
        state.dismissMessage()
    }

    func dismissRefreshError() {
        state.dismissRefreshError()
    }

    private func announce() {
        guard let message = state.message else { return }
        AccessibilityNotification.Announcement(message.text).post()
    }
}

extension RequestMessage {
    var text: String {
        switch self {
        case .resolved(let username, true):
            String(localized: """
                \(username) is now a writer. The role applies at their next sign-in or session refresh.
                """, locale: .app)
        case .resolved(let username, false):
            String(localized: "The request from \(username) was rejected.", locale: .app)
        case .failed(let username, _, let error):
            String(localized: "The request from \(username) was not resolved.", locale: .app) + " " + error.adminMessage
        }
    }

    var isFailure: Bool {
        if case .failed = self { return true }
        return false
    }
}

/// Writer requests: Pending, Approved or Rejected, with Approve and Reject.
struct WriterRequestsView: View {
    let model: AppModel
    @State private var requests: WriterRequestsModel

    init(model: AppModel) {
        self.model = model
        _requests = State(initialValue: WriterRequestsModel(service: model.admin, appModel: model))
    }

    private var state: WriterRequestsState { requests.state }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                Text("""
                    Approve a request to give the reader writer access. Their other roles are kept, \
                    and the new role applies at their next sign-in or session refresh.
                    """)
                    .font(.app(.subheadline))
                    .foregroundStyle(Color.Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Picker(selection: Binding { state.status } set: { status in
                    Task { await requests.select(status) }
                }) {
                    ForEach([RoleRequest.Status.pending, .approved, .rejected], id: \.self) { status in
                        Text(verbatim: status.label).tag(status)
                    }
                } label: {
                    Text("Status")
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("admin.requests.status")
                if let message = state.message {
                    NoticeView(tone: message.isFailure ? .error : .success, message: message.text)
                        .accessibilityIdentifier("admin.requests.message")
                }
                content
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
        }
        .background(Color.Theme.background)
        .navigationTitle(Text("Writer requests"))
        .refreshable { await requests.load() }
        // Every appearance loads again; the rows stay until it answers.
        .task {
            await requests.load()
            #if DEBUG
            requests.applyFixture()
            #endif
        }
        .sheet(isPresented: resolvingShown) {
            if let resolution = state.resolving {
                ResolutionSheet(resolution: resolution, model: requests)
            }
        }
    }

    @ViewBuilder private var content: some View {
        switch state.phase {
        case .loading:
            LoadingStateView(label: String(localized: "Loading writer requests…"))
        case .error(let error):
            ErrorStateView(
                title: String(localized: "Could not load writer requests"), error: error, message: error.adminMessage
            ) {
                Task { await requests.load() }
            }
            .accessibilityIdentifier("admin.requests.error")
        case .empty:
            emptyState
        case .ready:
            if let error = state.refreshError {
                NoticeView(tone: .warning, title: String(localized: "Could not refresh the writer requests"),
                           message: error.adminMessage)
            }
            ForEach(state.items) { request in
                WriterRequestCard(request: request, isBusy: state.busy.contains(request.id)) { approve in
                    requests.startResolution(request, approve: approve)
                }
            }
        }
    }

    @ViewBuilder private var emptyState: some View {
        switch state.status {
        case .pending:
            EmptyStateView(
                systemImage: "tray",
                title: String(localized: "Nothing waiting for review"),
                message: String(localized: """
                    When a reader asks to become a writer, the request appears here for review.
                    """)
            )
            .accessibilityIdentifier("admin.requests.empty")
        case .approved, .rejected:
            EmptyStateView(
                systemImage: "tray",
                title: state.status == .approved
                    ? String(localized: "No approved requests") : String(localized: "No rejected requests"),
                message: String(localized: "Decisions on writer requests are listed here.")
            )
            .accessibilityIdentifier("admin.requests.empty")
        }
    }

    private var resolvingShown: Binding<Bool> {
        Binding {
            requests.state.resolving != nil
        } set: { shown in
            if !shown { requests.cancelResolution() }
        }
    }
}

/// One request: who asked, why, when, and its decision or Approve and Reject.
private struct WriterRequestCard: View {
    let request: WriterRequest
    let isBusy: Bool
    let resolve: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Text(verbatim: request.username)
                        .font(.app(.headline))
                        .foregroundStyle(Color.Theme.textPrimary)
                    Spacer(minLength: 8)
                    BadgeView(text: request.status.label, color: request.status.color)
                }
                if let name = request.name {
                    Text(verbatim: name)
                        .font(.app(.subheadline))
                        .foregroundStyle(Color.Theme.textSecondary)
                }
                if let sent = AdminFormat.dateTime(request.createdTime) {
                    Text(verbatim: String(localized: "Sent \(sent)", locale: .app))
                        .font(.app(.caption))
                        .foregroundStyle(Color.Theme.textSecondary)
                }
                if let evidence = request.evidence.map(AdminRules.trimmed), !evidence.isEmpty {
                    Text(verbatim: evidence)
                        .font(.app(.subheadline))
                        .foregroundStyle(Color.Theme.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if request.status != .pending { decision }
            }
            .accessibilityElement(children: .combine)
            if request.status == .pending { actions }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.Theme.surface, in: RoundedRectangle(cornerRadius: ThemeTokens.cornerRadius))
        .accessibilityIdentifier("admin.request.\(request.id)")
    }

    @ViewBuilder private var decision: some View {
        let resolved = AdminFormat.dateTime(request.resolvedAt)
        if let resolved {
            let resolver = request.resolvedBy.map { " " + String(localized: "by \($0)", locale: .app) } ?? ""
            Text(verbatim: String(localized: "Resolved \(resolved)", locale: .app) + resolver)
                .font(.app(.caption))
                .foregroundStyle(Color.Theme.textSecondary)
        }
        if let reason = request.resolutionReason.map(AdminRules.trimmed), !reason.isEmpty {
            Text(verbatim: String(localized: "Reason: \(reason)", locale: .app))
                .font(.app(.subheadline))
                .foregroundStyle(Color.Theme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var actions: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { buttons }
            VStack(alignment: .leading, spacing: 8) { buttons }
        }
        .disabled(isBusy)
        .overlay(alignment: .trailing) {
            if isBusy { ProgressView() }
        }
    }

    @ViewBuilder private var buttons: some View {
        Button { resolve(true) } label: {
            Label("Approve", systemImage: "checkmark")
        }
        .buttonStyle(.borderedProminent)
        .tint(Color.Theme.success)
        .accessibilityLabel(Text(verbatim: String(localized: "Approve the writer request from \(request.username)",
            locale: .app)))
        .accessibilityIdentifier("admin.request.\(request.id).approve")
        Button(role: .destructive) { resolve(false) } label: {
            Label("Reject", systemImage: "xmark")
        }
        .buttonStyle(.bordered)
        .tint(Color.Theme.error)
        .accessibilityLabel(Text(verbatim: String(localized: "Reject the writer request from \(request.username)",
            locale: .app)))
        .accessibilityIdentifier("admin.request.\(request.id).reject")
    }
}
