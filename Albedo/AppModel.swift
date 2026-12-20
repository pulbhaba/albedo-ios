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

    /// Only Debug builds, whose Info.plist has the App Transport Security
    /// exception for the local stack, may use plain HTTP endpoints.
    #if DEBUG
    static let requiresHTTPS = false
    #else
    static let requiresHTTPS = true
    #endif

    let configuration: AppConfiguration?
    private(set) var state: State

    init(infoDictionary: [String: Any], requiresHTTPS: Bool = AppModel.requiresHTTPS) {
        do {
            configuration = try AppConfiguration(infoDictionary: infoDictionary, requiresHTTPS: requiresHTTPS)
            state = .signedOut
        } catch {
            configuration = nil
            state = .misconfigured(error.description)
        }
    }
}
