import AlbedoKit
import SwiftUI

/// Asks the auth service to email a password reset link. The confirmation is
/// the same whether or not the account exists.
struct PasswordResetView: View {
    let accounts: AccountService?

    @Environment(\.dismiss) private var dismiss
    @State private var username = ""
    @State private var result: PasswordResetResult?
    @State private var usernameError: FormMessage?
    @State private var isSubmitting = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("""
                    Enter your username. If the account exists, we send \
                    a link to reset the password to its email address.
                    """)
                    .foregroundStyle(Color.Theme.textSecondary)
                switch result {
                case .requested:
                    NoticeView(
                        tone: .success,
                        message: String(localized: """
                            If an account with that username exists, an email with a link to reset the password \
                            is on its way.
                            """)
                    )
                    .accessibilityIdentifier("passwordReset.confirmation")
                case .rateLimited:
                    NoticeView(tone: .error, message: FormMessage.rateLimited.text)
                case .unreachable:
                    NoticeView(tone: .error, message: FormMessage.accountServiceUnreachable.text)
                case nil:
                    EmptyView()
                }
                LabeledField(
                    label: String(localized: "Username"),
                    text: $username,
                    kind: .username,
                    error: usernameError,
                    identifier: "passwordReset.username"
                )
                Button {
                    Task { await submit() }
                } label: {
                    (isSubmitting ? Text("Sending…") : Text("Send reset link"))
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(isSubmitting)
                .accessibilityIdentifier("passwordReset.submit")
            }
            .padding(20)
        }
        .background(Color.Theme.background)
        .navigationTitle(Text("Reset your password"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Close") { dismiss() }
            }
        }
    }

    private func submit() async {
        guard !isSubmitting, let accounts else { return }
        let name = username.trimmingCharacters(in: .whitespacesAndNewlines)
        // Reserved names may still name an account, so only the format is checked.
        usernameError = name.isEmpty ? .usernameRequired
            : AccountRules.validateUsername(name) == .usernameRule ? .usernameRule : nil
        guard usernameError == nil else { return }
        isSubmitting = true
        defer { isSubmitting = false }
        result = await accounts.requestPasswordReset(username: name)
    }
}
