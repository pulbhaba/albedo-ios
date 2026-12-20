import AlbedoKit
import SwiftUI

/// The first screen while no one is signed in. Sign-in is wired up in a later change.
struct SignedOutView: View {
    var body: some View {
        VStack(spacing: 24) {
            Spacer()
            VStack(spacing: 8) {
                Text("Siththara")
                    .font(.largeTitle.bold())
                    .foregroundStyle(Color.Theme.textPrimary)
                Text("Serial novels to read and write.")
                    .font(.body)
                    .foregroundStyle(Color.Theme.textSecondary)
                    .multilineTextAlignment(.center)
            }
            Spacer()
            Button {
                // Sign-in with Authorization Code + PKCE arrives with issue #2.
            } label: {
                Text("Sign in")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
            }
            .foregroundStyle(Color.Theme.textPrimary)
            .background(Color.Theme.primary, in: RoundedRectangle(cornerRadius: ThemeTokens.cornerRadius))
            .disabled(true)
            .opacity(0.6)
            .accessibilityIdentifier("signInButton")
        }
        .padding(24)
    }
}

#Preview {
    SignedOutView()
        .background(Color.Theme.background)
        .preferredColorScheme(.dark)
}
