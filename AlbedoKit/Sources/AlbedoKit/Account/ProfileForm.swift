import Foundation

/// The editable profile on the Account screen.
public struct ProfileForm: Equatable, Sendable {
    public enum Field: String, CaseIterable, Sendable {
        case displayName, firstName, lastName, emailAddress
    }

    public var displayName: String
    public var firstName: String
    public var lastName: String
    public var emailAddress: String

    public init(displayName: String = "", firstName: String = "", lastName: String = "", emailAddress: String = "") {
        self.displayName = displayName
        self.firstName = firstName
        self.lastName = lastName
        self.emailAddress = emailAddress
    }

    public init(account: MyAccount) {
        self.init(
            displayName: account.displayName ?? "",
            firstName: account.firstName ?? "",
            lastName: account.lastName ?? "",
            emailAddress: account.emailAddress ?? ""
        )
    }

    public func validate() -> FormErrors<Field> {
        var errors = FormErrors<Field>()
        errors.fields[.displayName] = Self.optionalTextError(displayName, maximum: AccountRules.displayNameMaxLength)
        errors.fields[.firstName] = Self.optionalTextError(firstName, maximum: AccountRules.personNameMaxLength)
        errors.fields[.lastName] = Self.optionalTextError(lastName, maximum: AccountRules.personNameMaxLength)
        let email = AccountRules.trimmed(emailAddress)
        if email.isEmpty {
            errors.fields[.emailAddress] = .emailCannotBeRemoved
        } else if !AccountRules.isValidEmail(email) {
            errors.fields[.emailAddress] = .emailInvalid
        }
        return errors
    }

    private static func optionalTextError(_ value: String, maximum: Int) -> FormMessage? {
        let text = AccountRules.trimmed(value)
        if text.isEmpty { return nil }
        if AccountRules.codePointLength(text) > maximum { return .tooLong(maximum: maximum) }
        if AccountRules.hasDisallowedCharacter(text) { return .invisibleCharacters }
        return nil
    }

    /// Only the fields that differ from `account`, trimmed. A cleared pen
    /// name or first or last name is sent as `null`.
    public func update(from account: MyAccount) -> ProfileUpdate {
        func optional(_ value: String) -> String? {
            let text = AccountRules.trimmed(value)
            return text.isEmpty ? nil : text
        }
        func changed(_ value: String, from stored: String?) -> String?? {
            optional(value) == stored ? nil : .some(optional(value))
        }
        var update = ProfileUpdate()
        update.displayName = changed(displayName, from: account.displayName)
        update.firstName = changed(firstName, from: account.firstName)
        update.lastName = changed(lastName, from: account.lastName)
        let email = AccountRules.trimmed(emailAddress)
        if email != (account.emailAddress ?? "") {
            update.emailAddress = email
        }
        return update
    }

    /// Places a `PATCH /user/me` error next to the field it concerns.
    public static func errors(from error: APIError) -> FormErrors<Field> {
        guard case .status(let status, let message) = error else {
            return FormErrors(form: .accountServiceUnreachable)
        }
        if status == 409 {
            return FormErrors(fields: [.emailAddress: .emailInUse])
        }
        guard status == 400, !message.isEmpty else {
            return FormErrors(form: .profileSaveFailed)
        }
        guard let field = Field.allCases.first(where: { message.hasPrefix($0.rawValue) }) else {
            return FormErrors(form: .server(message))
        }
        if field == .emailAddress {
            return FormErrors(fields: [.emailAddress: .emailInvalid])
        }
        if message.contains("control or invisible formatting") {
            return FormErrors(fields: [field: .invisibleCharacters])
        }
        let labels: [Field: String] = [.displayName: "Pen name", .firstName: "First name", .lastName: "Last name"]
        let text = labels[field].map { message.replacingOccurrences(of: field.rawValue, with: $0) } ?? message
        return FormErrors(fields: [field: .server(text)])
    }
}

/// The password change form.
public struct PasswordChangeForm: Equatable, Sendable {
    public enum Field: Hashable, Sendable {
        case currentPassword, newPassword, confirmPassword
    }

    public var currentPassword: String
    public var newPassword: String
    public var confirmPassword: String

    public init(currentPassword: String = "", newPassword: String = "", confirmPassword: String = "") {
        self.currentPassword = currentPassword
        self.newPassword = newPassword
        self.confirmPassword = confirmPassword
    }

    public func validate() -> FormErrors<Field> {
        var errors = FormErrors<Field>()
        if currentPassword.isEmpty {
            errors.fields[.currentPassword] = .currentPasswordRequired
        }
        errors.fields[.newPassword] = AccountRules.validatePassword(newPassword)
        if confirmPassword.isEmpty {
            errors.fields[.confirmPassword] = .confirmNewPasswordRequired
        } else if confirmPassword != newPassword {
            errors.fields[.confirmPassword] = .passwordsDoNotMatch
        }
        return errors
    }

    /// Places a `PUT /user/me/password` error next to the field it concerns.
    public static func errors(from error: APIError) -> FormErrors<Field> {
        guard case .status(let status, let message) = error else {
            return FormErrors(form: .accountServiceUnreachable)
        }
        if status == 403 {
            if message.isEmpty || message.lowercased().contains("current password is incorrect") {
                return FormErrors(fields: [.currentPassword: .currentPasswordIncorrect])
            }
            return FormErrors(form: .passwordChangeBlocked)
        }
        if status == 400, !message.isEmpty {
            if message.hasPrefix("currentPassword") {
                return FormErrors(fields: [.currentPassword: .currentPasswordRequired])
            }
            if message.lowercased().hasPrefix("password") {
                return FormErrors(fields: [.newPassword: .server(message)])
            }
            return FormErrors(form: .server(message))
        }
        return FormErrors(form: .passwordChangeFailed)
    }
}

/// The Create account form, with the same fields and rules as the web sign-up.
public struct RegistrationForm: Equatable, Sendable {
    public enum Field: Hashable, Sendable {
        case username, displayName, emailAddress, password, confirmPassword
    }

    public var username: String
    public var displayName: String
    public var emailAddress: String
    public var password: String
    public var confirmPassword: String

    public init(
        username: String = "",
        displayName: String = "",
        emailAddress: String = "",
        password: String = "",
        confirmPassword: String = ""
    ) {
        self.username = username
        self.displayName = displayName
        self.emailAddress = emailAddress
        self.password = password
        self.confirmPassword = confirmPassword
    }

    public func validate() -> FormErrors<Field> {
        var errors = FormErrors<Field>()
        errors.fields[.username] = AccountRules.validateUsername(AccountRules.trimmed(username))
        let name = AccountRules.trimmed(displayName)
        if !name.isEmpty, AccountRules.codePointLength(name) > AccountRules.displayNameMaxLength {
            errors.fields[.displayName] = .tooLong(maximum: AccountRules.displayNameMaxLength)
        } else if name.unicodeScalars.contains(where: {
            $0.properties.generalCategory == .control || $0 == "\u{2028}" || $0 == "\u{2029}"
        }) {
            errors.fields[.displayName] = .singleLine
        } else if AccountRules.hasDisallowedCharacter(name) {
            errors.fields[.displayName] = .invisibleCharacters
        }
        let email = AccountRules.trimmed(emailAddress)
        if email.isEmpty {
            errors.fields[.emailAddress] = .emailRequired
        } else if !AccountRules.isValidEmail(email) {
            errors.fields[.emailAddress] = .emailInvalid
        }
        errors.fields[.password] = AccountRules.validatePassword(password)
        if confirmPassword.isEmpty {
            errors.fields[.confirmPassword] = .confirmPasswordRequired
        } else if confirmPassword != password {
            errors.fields[.confirmPassword] = .passwordsDoNotMatch
        }
        return errors
    }

    /// The request body: trimmed, without an empty display name.
    public var registration: Registration {
        let name = AccountRules.trimmed(displayName)
        return Registration(
            username: AccountRules.trimmed(username),
            password: password,
            emailAddress: AccountRules.trimmed(emailAddress),
            displayName: name.isEmpty ? nil : name
        )
    }

    /// Places a `POST /public/user/register` error next to the field it
    /// concerns. The service reports one problem at a time: `400` for invalid
    /// input, `409` for a taken username or email address, `429` when this
    /// address has signed up too often.
    public static func errors(from error: APIError) -> FormErrors<Field> {
        guard case .status(let status, let message) = error else {
            return FormErrors(form: .signUpServiceUnreachable)
        }
        if status == 429 {
            return FormErrors(form: .rateLimited)
        }
        if status == 409, message.isEmpty {
            return FormErrors(form: .accountConflict)
        }
        guard !message.isEmpty, status < 500 else {
            return FormErrors(form: .registrationFailed)
        }
        let lowered = message.lowercased()
        if lowered.hasPrefix("password") {
            return FormErrors(fields: [.password: .server(message)])
        }
        if message.contains("displayName") {
            let text = message.hasPrefix("displayName")
                ? "Display name" + message.dropFirst("displayName".count) : message
            return FormErrors(fields: [.displayName: .server(text)])
        }
        if message.hasPrefix("emailAddress must be a valid email address") {
            return FormErrors(fields: [.emailAddress: .emailInvalid])
        }
        if lowered.contains("email") {
            let text = message.hasPrefix("emailAddress")
                ? "Email address" + message.dropFirst("emailAddress".count) : message
            return FormErrors(fields: [.emailAddress: .server(text)])
        }
        if lowered.hasPrefix("username must be ") {
            return FormErrors(fields: [.username: .usernameRule])
        }
        if lowered.contains("username") {
            return FormErrors(fields: [.username: .server(message)])
        }
        return FormErrors(form: .server(message))
    }
}
