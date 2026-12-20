import AlbedoKit
import SwiftUI

/// Creates a reader account with the same fields and rules as the web sign-up,
/// then hands over to the hosted sign-in.
struct RegistrationView: View {
    let model: AppModel
    let onRegistered: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var form = RegistrationForm()
    @State private var errors = FormErrors<RegistrationForm.Field>()
    @State private var isSubmitting = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("Read novels on Siththara. You can ask to become a writer after signing up.")
                    .foregroundStyle(Color.Theme.textSecondary)
                if let message = errors.form {
                    NoticeView(tone: .error, message: message.text)
                        .accessibilityIdentifier("registration.formError")
                }
                fields
                Button {
                    Task { await submit() }
                } label: {
                    (isSubmitting ? Text("Creating account…") : Text("Create account"))
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(isSubmitting)
                .accessibilityIdentifier("registration.submit")
            }
            .padding(20)
        }
        .background(Color.Theme.background)
        .navigationTitle(Text("Create your account"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
        }
    }

    @ViewBuilder private var fields: some View {
        LabeledField(
            label: String(localized: "Username"),
            text: $form.username,
            kind: .username,
            hint: String(localized: """
                Used to sign in. 3–32 letters (A–Z), digits, '_', \
                '-' or '.', starting with a letter or digit.
                """),
            error: errors[.username],
            identifier: "registration.username"
        )
        LabeledField(
            label: String(localized: "Display name (optional)"),
            text: $form.displayName,
            hint: String(localized: "Shown to other readers instead of your username. Up to 50 characters."),
            error: errors[.displayName],
            identifier: "registration.displayName"
        )
        LabeledField(
            label: String(localized: "Email address"),
            text: $form.emailAddress,
            kind: .email,
            error: errors[.emailAddress],
            identifier: "registration.email"
        )
        LabeledField(
            label: String(localized: "Password"),
            text: $form.password,
            kind: .newPassword,
            hint: FormMessage.passwordRule.text,
            error: errors[.password],
            identifier: "registration.password"
        )
        LabeledField(
            label: String(localized: "Confirm password"),
            text: $form.confirmPassword,
            kind: .newPassword,
            error: errors[.confirmPassword],
            identifier: "registration.confirmPassword"
        )
    }

    private func submit() async {
        guard !isSubmitting, let accounts = model.accounts else { return }
        errors = form.validate()
        guard errors.isEmpty else { return }
        isSubmitting = true
        defer { isSubmitting = false }
        do {
            try await accounts.register(form.registration)
            onRegistered()
        } catch {
            errors = RegistrationForm.errors(from: error)
        }
    }
}
