import AlbedoKit
import Observation

/// App-wide state. Sign-in arrives in a later change; until then the app is
/// always signed out.
@MainActor
@Observable
final class AppModel {
    enum State: Equatable {
        case signedOut
        /// The build configuration is missing or invalid; the message names the key.
        case misconfigured(String)
    }

    let configuration: AppConfiguration?
    private(set) var state: State

    init(infoDictionary: [String: Any]) {
        do {
            configuration = try AppConfiguration(infoDictionary: infoDictionary)
            state = .signedOut
        } catch {
            configuration = nil
            state = .misconfigured(error.description)
        }
    }
}
