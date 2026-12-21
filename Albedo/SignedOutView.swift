import AlbedoKit
import AuthenticationServices
import SwiftUI

/// The first screen while no one is signed in: sign in, create an account or
/// reset a forgotten password.
struct SignedOutView: View {
    let model: AppModel
    @Environment(\.webAuthenticationSession) private var webAuthenticationSession
    @State private var showsRegistration = false
    @State private var showsPasswordReset = false
    /// Sign-in starts once the Create account sheet has gone, so the web
    /// authentication sheet is not presented over a dismissing one.
    @State private var signInAfterRegistration = false

    var body: some View {
        VStack(spacing: 24) {
            Spacer()
            VStack(spacing: 8) {
                Text("Siththara")
                    .font(.app(.largeTitle, weight: .bold))
                    .foregroundStyle(Color.Theme.textPrimary)
                Text("Serial novels to read and write.")
                    .font(.app(.body))
                    .foregroundStyle(Color.Theme.textSecondary)
                    .multilineTextAlignment(.center)
            }
            Spacer()
            messages
            VStack(spacing: 12) {
                Button {
                    signIn()
                } label: {
                    if model.isSigningIn {
                        ProgressView().tint(Color.Theme.textPrimary)
                    } else {
                        Text("Sign in")
                    }
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(model.isSigningIn)
                .accessibilityIdentifier("signInButton")

                Button("Create account") {
                    showsRegistration = true
                }
                .font(.app(.headline))
                .foregroundStyle(Color.Theme.link)
                .padding(.vertical, 8)
                .accessibilityIdentifier("createAccountButton")

                Button("Forgot password?") {
                    showsPasswordReset = true
                }
                .font(.app(.subheadline))
                .foregroundStyle(Color.Theme.textSecondary)
                .accessibilityIdentifier("forgotPasswordButton")
            }
        }
        .padding(24)
        #if DEBUG
        .onAppear {
            // Debug fixture for screenshots; see Fixtures.swift.
            showsRegistration = ProcessInfo.processInfo.environment["ALBEDO_FIXTURE_SHEET"] == "register"
        }
        #endif
        .sheet(isPresented: $showsRegistration, onDismiss: {
            if signInAfterRegistration {
                signInAfterRegistration = false
                signIn()
            }
        }, content: {
            NavigationStack {
                RegistrationView(model: model) {
                    model.accountCreated()
                    signInAfterRegistration = true
                    showsRegistration = false
                }
            }
        })
        .sheet(isPresented: $showsPasswordReset) {
            NavigationStack {
                PasswordResetView(accounts: model.accounts)
            }
        }
    }

    @ViewBuilder private var messages: some View {
        if let error = model.signInError {
            NoticeView(tone: .error, message: error == .unreachable
                ? String(localized: "Could not reach the sign-in service. Check your connection and try again.")
                : String(localized: "Sign-in did not complete. Please try again."))
        } else if let notice = model.notice {
            switch notice {
            case .passwordChanged:
                NoticeView(tone: .success, message: String(localized: """
                    Password changed — sign \
                    in with your new password
                    """))
            case .sessionExpired:
                NoticeView(tone: .info, message: String(localized: "Your session has ended. Sign in again."))
            case .accountCreated:
                NoticeView(tone: .success, message: String(localized: """
                    Your account is ready. Sign \
                    in to start reading.
                    """))
            }
        }
    }

    private func signIn() {
        let authenticator = SystemWebAuthenticator(session: webAuthenticationSession)
        Task {
            await model.signIn(using: authenticator)
        }
    }
}

#Preview {
    SignedOutView(model: AppModel(infoDictionary: [:]))
        .background(Color.Theme.background)
        .preferredColorScheme(.dark)
}
