import AlbedoKit
import SwiftUI

@main
struct AlbedoApp: App {
    @State private var model = AppModel(infoDictionary: Bundle.main.infoDictionary ?? [:])

    var body: some Scene {
        WindowGroup {
            RootView(model: model)
                .preferredColorScheme(.dark)
        }
    }
}
