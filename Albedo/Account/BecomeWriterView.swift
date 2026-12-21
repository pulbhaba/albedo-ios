import AlbedoKit
import SwiftUI

/// Lets a reader ask an administrator for the writer role.
struct BecomeWriterView: View {
    let model: AppModel

    static let defaultEvidence = "Requested writer access from the Become a writer page."

    @State private var state: WriterRequestState?
    @State private var loadFailed = false
    @State private var evidence = ""
    @State private var isSubmitting = false
    @State private var isRefreshing = false
    @State private var message: (text: String, isError: Bool)?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("""
                    Writers create novels and publish them chapter by \
                    chapter. An administrator reviews each request.
                    """)
                    .foregroundStyle(Color.Theme.textSecondary)
                if let state {
                    Card { content(for: state) }
                } else if loadFailed {
                    NoticeView(tone: .error, message: String(localized: "Could not check your writer access request."))
                    Button("Try again") { Task { await load() } }
                        .buttonStyle(PrimaryButtonStyle())
                } else {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 40)
                }
            }
            .padding(20)
        }
        .task { await load() }
        .refreshable { await load() }
    }

    @ViewBuilder private func content(for state: WriterRequestState) -> some View {
        Text("Request writer access").font(.app(.title3, weight: .semibold)).foregroundStyle(Color.Theme.textPrimary)
        statusNotice(for: state)
        if let message {
            NoticeView(tone: message.isError ? .error : .success, message: message.text)
        }
        actions(for: state)
    }

    @ViewBuilder private func statusNotice(for state: WriterRequestState) -> some View {
        switch state {
        case .pending:
            NoticeView(
                tone: .info,
                title: String(localized: "Request pending"),
                message: String(localized: "An administrator will review your request.")
            )
            .accessibilityIdentifier("becomeWriter.pending")
        case .approved:
            NoticeView(
                tone: .success,
                title: String(localized: "Your request was approved"),
                message: String(localized: "Refresh your access to start writing.")
            )
        case .rejected(let reason):
            NoticeView(
                tone: .warning,
                title: String(localized: "Your last request was declined"),
                message: reason.map { String(localized: "Reason: \($0)", locale: .app) + "\n" + Self.sendAgain }
                    ?? Self.sendAgain
            )
        case .none:
            EmptyView()
        }
    }

    private static var sendAgain: String {
        String(localized: "You can send a new request.")
    }

    @ViewBuilder private func actions(for state: WriterRequestState) -> some View {
        if state == .approved {
            Button {
                Task { await refreshAccess() }
            } label: {
                isRefreshing ? Text("Refreshing access…") : Text("Refresh access")
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(isRefreshing)
            .accessibilityIdentifier("becomeWriter.refresh")
        } else if state.canRequest {
            LabeledField(
                label: String(localized: "About your writing (optional)"),
                text: $evidence,
                hint: String(localized: "Tell the administrators what you would like to write."),
                identifier: "becomeWriter.evidence"
            )
            Button {
                Task { await submit() }
            } label: {
                isSubmitting ? Text("Sending request…") : Text("Request writer access")
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(isSubmitting)
            .accessibilityIdentifier("becomeWriter.submit")
        }
    }

    private func load() async {
        guard let accounts = model.accounts else { return }
        do {
            state = WriterRequestState(requests: try await accounts.myRoleRequests())
            loadFailed = false
        } catch {
            loadFailed = state == nil
        }
    }

    private func submit() async {
        guard let accounts = model.accounts, state?.canRequest == true, !isSubmitting else { return }
        isSubmitting = true
        message = nil
        defer { isSubmitting = false }
        let text = evidence.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            _ = try await accounts.requestWriterRole(evidence: text.isEmpty ? Self.defaultEvidence : text)
            state = .pending
            message = (String(localized: "Request sent. An administrator will review it."), false)
        } catch {
            // The service's text is never shown: a `400` means a request is pending or the role is held.
            let text = error.statusCode == 400
                ? String(localized: "You already have a pending request or writer access. Refresh to see it.")
                : String(localized: "Could not request writer access.")
            message = (text, true)
            await load()
        }
    }

    /// A token refresh loads the account's current roles, including an approved writer role.
    private func refreshAccess() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        message = nil
        defer { isRefreshing = false }
        do {
            let session = try await model.refreshSession()
            if session.has(.editor) {
                model.open(.myNovels)
            } else {
                message = (String(localized: "Writer access is not active yet. Sign out and sign in again."), true)
            }
        } catch {
            message = (String(localized: "Could not refresh your access. Sign out and sign in again."), true)
        }
    }
}
