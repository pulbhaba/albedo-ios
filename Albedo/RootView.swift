import SwiftUI

struct RootView: View {
    let model: AppModel

    var body: some View {
        NavigationStack {
            Group {
                switch model.state {
                case .signedOut:
                    SignedOutView()
                case .misconfigured(let message):
                    ConfigurationErrorView(message: message)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.Theme.background)
        }
    }
}

struct ConfigurationErrorView: View {
    let message: String

    var body: some View {
        ContentUnavailableView {
            Label("The app is not configured", systemImage: "exclamationmark.triangle")
                .foregroundStyle(Color.Theme.error)
        } description: {
            Text(verbatim: message)
                .foregroundStyle(Color.Theme.textSecondary)
        }
    }
}

#Preview {
    RootView(model: AppModel(infoDictionary: [:]))
        .preferredColorScheme(.dark)
}
