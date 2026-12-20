import AlbedoKit
import SwiftUI

struct RootView: View {
    let model: AppModel

    var body: some View {
        Group {
            switch model.state {
            case .restoring:
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.Theme.background)
            case .signedOut:
                NavigationStack {
                    SignedOutView(model: model)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color.Theme.background)
                }
            case .signedIn(let session):
                MainView(model: model, session: session)
            case .misconfigured(let message):
                ConfigurationErrorView(message: message)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.Theme.background)
            }
        }
        .onOpenURL { url in
            model.handle(url)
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
