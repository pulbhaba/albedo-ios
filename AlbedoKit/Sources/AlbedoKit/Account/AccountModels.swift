import Foundation

/// The signed-in account, as `GET /user/me` returns it.
public struct MyAccount: Decodable, Equatable, Sendable {
    public let username: String
    public let firstName: String?
    public let lastName: String?
    public let emailAddress: String?
    /// The pen name shown to other users.
    public let displayName: String?
    public let roles: [String]
    /// Server local time without a zone, such as `2026-03-01T09:30:00`.
    public let createdTime: String?

    public init(
        username: String,
        firstName: String? = nil,
        lastName: String? = nil,
        emailAddress: String? = nil,
        displayName: String? = nil,
        roles: [String] = [],
        createdTime: String? = nil
    ) {
        self.username = username
        self.firstName = firstName
        self.lastName = lastName
        self.emailAddress = emailAddress
        self.displayName = displayName
        self.roles = roles
        self.createdTime = createdTime
    }

    enum CodingKeys: String, CodingKey {
        case username, firstName, lastName, emailAddress, displayName, roles, createdTime
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        username = try container.decode(String.self, forKey: .username)
        firstName = try container.decodeIfPresent(String.self, forKey: .firstName)
        lastName = try container.decodeIfPresent(String.self, forKey: .lastName)
        emailAddress = try container.decodeIfPresent(String.self, forKey: .emailAddress)
        displayName = try container.decodeIfPresent(String.self, forKey: .displayName)
        roles = (try? container.decodeIfPresent([String].self, forKey: .roles)) ?? []
        createdTime = try? container.decodeIfPresent(String.self, forKey: .createdTime)
    }

    /// The calendar day of `createdTime` at midnight UTC, so the day shown
    /// never shifts with the device's time zone; format it in UTC.
    public var memberSince: Date? {
        guard let createdTime, createdTime.count >= 10 else { return nil }
        let parts = createdTime.prefix(10).split(separator: "-")
        guard parts.count == 3, let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]),
              parts[0].count == 4, parts[1].count == 2, parts[2].count == 2
        else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        return calendar.date(from: DateComponents(year: year, month: month, day: day))
    }
}

/// A partial profile update for `PATCH /user/me`. A field that is `nil` is
/// left out; `.some(nil)` is sent as JSON `null`, which clears it.
public struct ProfileUpdate: Encodable, Equatable, Sendable {
    public var displayName: String??
    public var firstName: String??
    public var lastName: String??
    /// The email address cannot be cleared.
    public var emailAddress: String?

    public init(
        displayName: String?? = nil,
        firstName: String?? = nil,
        lastName: String?? = nil,
        emailAddress: String? = nil
    ) {
        self.displayName = displayName
        self.firstName = firstName
        self.lastName = lastName
        self.emailAddress = emailAddress
    }

    public var isEmpty: Bool {
        displayName == nil && firstName == nil && lastName == nil && emailAddress == nil
    }

    enum CodingKeys: String, CodingKey {
        case displayName, firstName, lastName, emailAddress
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        for (key, value) in [(CodingKeys.displayName, displayName), (.firstName, firstName), (.lastName, lastName)] {
            guard let value else { continue }
            if let text = value {
                try container.encode(text, forKey: key)
            } else {
                try container.encodeNil(forKey: key)
            }
        }
        try container.encodeIfPresent(emailAddress, forKey: .emailAddress)
    }
}

/// A sign-up for `POST /public/user/register`.
public struct Registration: Encodable, Equatable, Sendable {
    public let username: String
    public let password: String
    public let emailAddress: String
    public let displayName: String?

    public init(username: String, password: String, emailAddress: String, displayName: String?) {
        self.username = username
        self.password = password
        self.emailAddress = emailAddress
        self.displayName = displayName
    }
}

/// A request for another role (`ROLE_EDITOR`: a writer request).
public struct RoleRequest: Decodable, Equatable, Sendable {
    public enum Status: String, Decodable, Sendable {
        case pending = "PENDING"
        case approved = "APPROVED"
        case rejected = "REJECTED"
    }

    public let id: String
    public let requestedRole: String
    public let status: Status
    public let resolutionReason: String?

    public init(
        id: String,
        requestedRole: String = Role.editor.rawValue,
        status: Status,
        resolutionReason: String? = nil
    ) {
        self.id = id
        self.requestedRole = requestedRole
        self.status = status
        self.resolutionReason = resolutionReason
    }

    enum CodingKeys: String, CodingKey {
        case id, requestedRole, status, resolutionReason
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let number = try? container.decode(Int.self, forKey: .id) {
            id = String(number)
        } else {
            id = try container.decode(String.self, forKey: .id)
        }
        requestedRole = try container.decodeIfPresent(String.self, forKey: .requestedRole) ?? ""
        status = try container.decode(Status.self, forKey: .status)
        resolutionReason = try container.decodeIfPresent(String.self, forKey: .resolutionReason)
    }
}

/// What the Become a writer screen shows, from the account's requests
/// (newest first).
public enum WriterRequestState: Equatable, Sendable {
    case none
    case pending
    case approved
    case rejected(reason: String?)

    public init(requests: [RoleRequest]) {
        // Only the latest writer request describes the current state.
        guard let latest = requests.first(where: { $0.requestedRole == Role.editor.rawValue }) else {
            self = .none
            return
        }
        switch latest.status {
        case .pending:
            self = .pending
        case .approved:
            self = .approved
        case .rejected:
            let reason = latest.resolutionReason?.trimmingCharacters(in: .whitespacesAndNewlines)
            self = .rejected(reason: reason?.isEmpty == false ? reason : nil)
        }
    }

    /// A new request may be sent unless one is pending or already approved.
    public var canRequest: Bool {
        switch self {
        case .none, .rejected: true
        case .pending, .approved: false
        }
    }
}
