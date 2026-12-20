import Foundation

/// The top-level areas of the signed-in app.
public enum AppArea: String, CaseIterable, Identifiable, Sendable {
    public var id: String { rawValue }

    case novels
    case library
    case myNovels = "my-novels"
    case admin
    case becomeWriter = "become-writer"
    case account

    /// Whether an account with `roles` may open this area. Roles are
    /// independent: an editor without `ROLE_USER` has no reader areas, and an
    /// admin without `ROLE_EDITOR` has no writer area.
    public func isAllowed(for roles: Set<Role>) -> Bool {
        switch self {
        case .novels, .library:
            roles.contains(.user)
        case .becomeWriter:
            roles.contains(.user) && !roles.contains(.editor)
        case .myNovels:
            roles.contains(.editor)
        case .admin:
            roles.contains(.admin)
        case .account:
            true
        }
    }

    /// The areas to show, in tab order.
    public static func allowed(for roles: Set<Role>) -> [AppArea] {
        allCases.filter { $0.isAllowed(for: roles) }
    }

    /// The first allowed of Novels, My novels and Admin; Account when none is.
    public static func start(for roles: Set<Role>) -> AppArea {
        [.novels, .myNovels, .admin].first { $0.isAllowed(for: roles) } ?? .account
    }

    /// The area a link such as `org.akbo.albedo.novels:/open/admin` names, or
    /// `nil` when the URL is not an area link (the OAuth redirect, for example).
    public static func linked(from url: URL, scheme: String) -> AppArea? {
        guard url.scheme?.lowercased() == scheme.lowercased() else { return nil }
        var segments = url.path.split(separator: "/").map(String.init)
        // `scheme://open/admin` puts the first segment in the host.
        if let host = url.host, !host.isEmpty {
            segments.insert(host, at: 0)
        }
        guard segments.count == 2, segments[0] == "open" else { return nil }
        return AppArea(rawValue: segments[1])
    }
}
