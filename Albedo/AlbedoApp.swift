import AlbedoKit
import SwiftUI

@main
struct AlbedoApp: App {
    @State private var model = AppModel(infoDictionary: Bundle.main.infoDictionary ?? [:])

    var body: some Scene {
        WindowGroup {
            RootView(model: model)
                .preferredColorScheme(.dark)
                // Text, numbers and dates in the app's language, also on a
                // device whose language the app does not have.
                .environment(\.locale, .app)
        }
    }
}
