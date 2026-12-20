import Foundation

/// An account as administrators see it (`AdminUserDto`). Times are server
/// local time without a zone.
public struct AdminUser: Decodable, Equatable, Identifiable, Sendable {
    public var id: String { username }

    public let username: String
    public let firstName: String?
    public let lastName: String?
    public let emailAddress: String?
    /// The pen name.
    public let displayName: String?
    /// Role names as the service sends them; independent, none implies another.
    public let roles: [String]
    public let enabled: Bool
    /// Sign-in is locked for a while after repeated failed attempts.
    public let locked: Bool
    public let createdTime: String?
    public let lastUpdatedTime: String?

    public init(
        username: String,
        firstName: String? = nil,
        lastName: String? = nil,
        emailAddress: String? = nil,
        displayName: String? = nil,
        roles: [String] = [],
        enabled: Bool = true,
        locked: Bool = false,
        createdTime: String? = nil,
        lastUpdatedTime: String? = nil
    ) {
        self.username = username
        self.firstName = firstName
        self.lastName = lastName
        self.emailAddress = emailAddress
        self.displayName = displayName
        self.roles = roles
        self.enabled = enabled
        self.locked = locked
        self.createdTime = createdTime
        self.lastUpdatedTime = lastUpdatedTime
    }

    enum CodingKeys: String, CodingKey {
        case username, firstName, lastName, emailAddress, displayName, roles, enabled, locked
        case createdTime, lastUpdatedTime
    }

    /// `username`, `roles` and `enabled` are required: an account without
    /// them cannot be shown or changed safely.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        username = try container.decode(String.self, forKey: .username)
        firstName = try? container.decodeIfPresent(String.self, forKey: .firstName)
        lastName = try? container.decodeIfPresent(String.self, forKey: .lastName)
        emailAddress = try? container.decodeIfPresent(String.self, forKey: .emailAddress)
        displayName = try? container.decodeIfPresent(String.self, forKey: .displayName)
        roles = try container.decode([String].self, forKey: .roles)
        enabled = try container.decode(Bool.self, forKey: .enabled)
        locked = (try? container.decodeIfPresent(Bool.self, forKey: .locked)) ?? false
        createdTime = try? container.decodeIfPresent(String.self, forKey: .createdTime)
        lastUpdatedTime = try? container.decodeIfPresent(String.self, forKey: .lastUpdatedTime)
    }

    /// The roles the app knows, in display order.
    public var knownRoles: [Role] {
        Role.allCases.filter { roles.contains($0.rawValue) }
    }

    public func has(_ role: Role) -> Bool {
        roles.contains(role.rawValue)
    }

    /// The pen name, else first and last name; `nil` when the account has none.
    public var name: String? {
        if let pen = displayName?.trimmingCharacters(in: .whitespacesAndNewlines), !pen.isEmpty { return pen }
        return AdminNames.fullName(firstName, lastName)
    }

    /// First and last name; `nil` when neither is set.
    public var fullName: String? {
        AdminNames.fullName(firstName, lastName)
    }
}

enum AdminNames {
    static func fullName(_ first: String?, _ last: String?) -> String? {
        let parts = [first, last]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }
}

/// One page of an administration list; `total` counts matches across all pages.
public struct AdminPage<Item: Sendable & Equatable>: Equatable, Sendable {
    public let items: [Item]
    public let total: Int

    public init(items: [Item], total: Int) {
        self.items = items
        self.total = total
    }
}

/// The filters of the user list; `nil` means any.
public struct UserFilters: Equatable, Hashable, Sendable {
    public var query: String
    public var role: Role?
    public var enabled: Bool?

    public init(query: String = "", role: Role? = nil, enabled: Bool? = nil) {
        self.query = query
        self.role = role
        self.enabled = enabled
    }

    /// The search text as sent: trimmed and cut to `AdminRules.maxQuery` characters.
    public var searchText: String {
        String(query.trimmingCharacters(in: .whitespacesAndNewlines).prefix(AdminRules.maxQuery))
    }

    public var isFiltered: Bool {
        !searchText.isEmpty || role != nil || enabled != nil
    }
}

/// A writer request: a role request on the auth service (`/admin/promotions`).
public struct WriterRequest: Decodable, Equatable, Identifiable, Sendable {
    public let id: String
    public let username: String
    public let firstName: String?
    public let lastName: String?
    public let requestedRole: String?
    /// Why the reader wants to write, in their words.
    public let evidence: String?
    public let status: RoleRequest.Status
    public let resolvedBy: String?
    public let resolvedAt: String?
    public let resolutionReason: String?
    public let createdTime: String?

    public init(
        id: String,
        username: String,
        firstName: String? = nil,
        lastName: String? = nil,
        requestedRole: String? = Role.editor.rawValue,
        evidence: String? = nil,
        status: RoleRequest.Status = .pending,
        resolvedBy: String? = nil,
        resolvedAt: String? = nil,
        resolutionReason: String? = nil,
        createdTime: String? = nil
    ) {
        self.id = id
        self.username = username
        self.firstName = firstName
        self.lastName = lastName
        self.requestedRole = requestedRole
        self.evidence = evidence
        self.status = status
        self.resolvedBy = resolvedBy
        self.resolvedAt = resolvedAt
        self.resolutionReason = resolutionReason
        self.createdTime = createdTime
    }

    enum CodingKeys: String, CodingKey {
        case id, username, firstName, lastName, requestedRole, evidence, status
        case resolvedBy, resolvedAt, resolutionReason, createdTime
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let number = try? container.decode(Int.self, forKey: .id) {
            id = String(number)
        } else {
            id = try container.decode(String.self, forKey: .id)
        }
        username = try container.decode(String.self, forKey: .username)
        firstName = try? container.decodeIfPresent(String.self, forKey: .firstName)
        lastName = try? container.decodeIfPresent(String.self, forKey: .lastName)
        requestedRole = try? container.decodeIfPresent(String.self, forKey: .requestedRole)
        evidence = try? container.decodeIfPresent(String.self, forKey: .evidence)
        status = try container.decode(RoleRequest.Status.self, forKey: .status)
        resolvedBy = try? container.decodeIfPresent(String.self, forKey: .resolvedBy)
        resolvedAt = try? container.decodeIfPresent(String.self, forKey: .resolvedAt)
        resolutionReason = try? container.decodeIfPresent(String.self, forKey: .resolutionReason)
        createdTime = try? container.decodeIfPresent(String.self, forKey: .createdTime)
    }

    /// First and last name; `nil` when neither is set.
    public var name: String? {
        AdminNames.fullName(firstName, lastName)
    }
}
