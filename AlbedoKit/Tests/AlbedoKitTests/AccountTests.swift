@testable import AlbedoKit
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing

struct AccountRulesTests {
    @Test(arguments: ["abc", "reader_1", "a.b-c", "A1-", "x" + String(repeating: "y", count: 31)])
    func acceptsValidUsernames(username: String) {
        #expect(AccountRules.validateUsername(username) == nil)
    }

    @Test(arguments: [
        "ab", "_abc", ".abc", "abc.", "a..b", "with space", "ünï", String(repeating: "a", count: 33), "a/b"
    ])
    func rejectsInvalidUsernames(username: String) {
        #expect(AccountRules.validateUsername(username) == .usernameRule)
    }

    @Test func rejectsReservedAndEmptyUsernames() {
        #expect(AccountRules.validateUsername("ME") == .usernameNotAvailable)
        #expect(AccountRules.validateUsername("oauth2") == .usernameNotAvailable)
        #expect(AccountRules.validateUsername("") == .usernameRequired)
    }

    @Test func checksThePasswordPolicy() {
        #expect(AccountRules.validatePassword("Correct-Horse-9") == nil)
        #expect(AccountRules.validatePassword("Short-9a") == .passwordRule)
        #expect(AccountRules.validatePassword("NoDigitsHere!!") == .passwordRule)
        #expect(AccountRules.validatePassword("nouppercase-99") == .passwordRule)
        #expect(AccountRules.validatePassword("NOLOWERCASE-99") == .passwordRule)
        #expect(AccountRules.validatePassword("NoSymbolsHere99") == .passwordRule)
        #expect(AccountRules.validatePassword("Has Space-9abc") == .passwordRule)
    }

    @Test func findsInvisibleCharacters() {
        #expect(!AccountRules.hasDisallowedCharacter("Ana Perera"))
        #expect(!AccountRules.hasDisallowedCharacter("සිත්තරා"))
        #expect(!AccountRules.hasDisallowedCharacter("👩\u{200D}💻"))
        #expect(AccountRules.hasDisallowedCharacter("Ana\u{200B}"))
        #expect(AccountRules.hasDisallowedCharacter("\u{200D}Ana"))
        #expect(AccountRules.hasDisallowedCharacter("Ana\u{202E}"))
        #expect(AccountRules.hasDisallowedCharacter("Ana\nPerera"))
        #expect(AccountRules.hasDisallowedCharacter("Ana\u{2028}"))
    }

    @Test func namesFollowTheSharedJoinerRule() {
        // A joiner after the al-lakuna (Sinhala conjuncts), ZWNJ + ZWJ after a virama, emoji sequences.
        #expect(!AccountRules.hasDisallowedCharacter("ශ්\u{200D}රී"))
        #expect(!AccountRules.hasDisallowedCharacter("क\u{094D}\u{200C}\u{200D}ष"))
        #expect(!AccountRules.hasDisallowedCharacter("👩\u{200D}🚀"))
        // Leading, trailing or doubled joiners and zero-width spaces are refused.
        #expect(AccountRules.hasDisallowedCharacter("Ana\u{200D}"))
        #expect(AccountRules.hasDisallowedCharacter("A\u{200D}\u{200D}na"))
        #expect(AccountRules.hasDisallowedCharacter("Ana\u{FEFF}"))
        // Unassigned code points are left to the service.
        #expect(!AccountRules.hasDisallowedCharacter("pen\u{0378}name"))
        #expect(AccountRules.hasDisallowedCharacter("pen\u{E000}name"))
    }

    @Test(arguments: ["ana\u{200D}@example.com", "ana@exa\u{200C}mple.com", "\u{200B}ana@example.com",
                      "ana@example.com\u{202E}", "a\u{E000}na@example.com"])
    func emailsRefuseEveryHiddenCharacter(email: String) {
        #expect(AccountRules.hasHiddenCharacter(inEmail: email))
        #expect(!AccountRules.isValidEmail(email))
        #expect(RegistrationForm(emailAddress: email).validate()[.emailAddress] == .emailInvalid)
        var profile = ProfileForm(emailAddress: email)
        profile.displayName = "Ana"
        #expect(profile.validate()[.emailAddress] == .emailInvalid)
    }

    @Test func emailsRefuseUnassignedCodePoints() {
        #expect(AccountRules.hasHiddenCharacter(inEmail: "ana\u{0378}@example.com"))
        #expect(RegistrationForm(emailAddress: "ana\u{0378}@example.com").validate()[.emailAddress] == .emailInvalid)
        // Names keep accepting them (older iOS data does not know newer characters).
        #expect(!AccountRules.hasDisallowedCharacter("ana\u{0378}"))
    }

    @Test func trimsWhiteSpaceByCodePoint() {
        #expect(AccountRules.trimmed("\u{200B}ana@example.com") == "\u{200B}ana@example.com")
        #expect(AccountRules.trimmed("Ana\u{00A0}") == "Ana")
        #expect(AccountRules.trimmed("Ana\u{1F}") == "Ana")
        #expect(AccountRules.trimmed(" \u{3000}Ana\n") == "Ana")
        #expect(AccountRules.trimmed(" \u{1C} ").isEmpty)
    }

    @Test func emailsWithoutHiddenCharactersStayValid() {
        #expect(AccountRules.isValidEmail("ana@example.com"))
        #expect(AccountRules.isValidEmail("සිත්තර@example.lk"))
    }
}

struct ProfileFormTests {
    private let account = MyAccount(
        username: "ana",
        firstName: "Ana",
        lastName: nil,
        emailAddress: "ana@example.com",
        displayName: "Ana Writes",
        roles: ["ROLE_USER"],
        createdTime: "2026-03-01T23:30:00"
    )

    @Test func validatesThePenName() {
        var form = ProfileForm(account: account)
        #expect(form.validate().isEmpty)
        form.displayName = String(repeating: "අ", count: 51)
        #expect(form.validate()[.displayName] == .tooLong(maximum: 50))
        form.displayName = String(repeating: "අ", count: 50)
        #expect(form.validate()[.displayName] == nil)
        form.displayName = "Ana\u{200E}"
        #expect(form.validate()[.displayName] == .invisibleCharacters)
        form.displayName = "ශ්\u{200D}රී Writes"
        #expect(form.validate()[.displayName] == nil)
        form.firstName = "\u{200D}Ana"
        #expect(form.validate()[.firstName] == .invisibleCharacters)
        form.firstName = "ශ්\u{200D}රී"
        form.lastName = "pen\u{0378}name"
        #expect(form.validate()[.firstName] == nil)
        #expect(form.validate()[.lastName] == nil)
        form.displayName = "   "
        #expect(form.validate()[.displayName] == nil)
    }

    @Test func requiresAValidEmail() {
        var form = ProfileForm(account: account)
        form.emailAddress = " "
        #expect(form.validate()[.emailAddress] == .emailCannotBeRemoved)
        form.emailAddress = "not-an-email"
        #expect(form.validate()[.emailAddress] == .emailInvalid)
        form.emailAddress = "a@b@c"
        #expect(form.validate()[.emailAddress] == .emailInvalid)
        form.firstName = String(repeating: "x", count: 101)
        #expect(form.validate()[.firstName] == .tooLong(maximum: 100))
    }

    @Test func sendsOnlyChangedFieldsAndNullForCleared() throws {
        var form = ProfileForm(account: account)
        #expect(form.update(from: account).isEmpty)
        form.displayName = "  "
        form.lastName = " Perera "
        let update = form.update(from: account)
        #expect(update == ProfileUpdate(displayName: .some(nil), lastName: .some("Perera")))
        let data = try JSONEncoder().encode(update)
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object.keys.sorted() == ["displayName", "lastName"])
        #expect(object["displayName"] is NSNull)
        #expect(object["lastName"] as? String == "Perera")
    }

    @Test func mapsServerErrorsToFields() {
        #expect(ProfileForm.errors(from: .status(409, message: "taken"))[.emailAddress] == .emailInUse)
        #expect(ProfileForm.errors(from: .status(400, message: "displayName must be at most 50 characters"))
            .fields[.displayName] == .tooLong(maximum: 50))
        let invisible = "lastName must not contain control or invisible formatting characters"
        #expect(ProfileForm.errors(from: .status(400, message: invisible))
            .fields[.lastName] == .invisibleCharacters)
        #expect(ProfileForm.errors(from: .status(400, message: "emailAddress must be valid"))
            .fields[.emailAddress] == .emailInvalid)
        #expect(ProfileForm.errors(from: .status(400, message: "Unknown field: x")).form == .profileSaveFailed)
        #expect(ProfileForm.errors(from: .status(500, message: "")).form == .profileSaveFailed)
        #expect(ProfileForm.errors(from: .unreachable).form == .accountServiceUnreachable)
    }

    @Test func memberSinceKeepsTheCalendarDay() throws {
        let date = try #require(account.memberSince)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let day = calendar.dateComponents([.year, .month, .day], from: date)
        #expect(day == DateComponents(year: 2026, month: 3, day: 1))
        #expect(MyAccount(username: "x", createdTime: "garbage").memberSince == nil)
    }

    @Test func decodesTheAccount() throws {
        let json = #"""
            {"id":7,"username":"ana","firstName":null,"emailAddress":"a@b.c","displayName":"Ana",
             "roles":["ROLE_USER"],"createdTime":"2026-03-01T09:30:00"}
            """#
        let decoded = try JSONDecoder().decode(MyAccount.self, from: Data(json.utf8))
        #expect(decoded.username == "ana")
        #expect(decoded.roles == ["ROLE_USER"])
        #expect(decoded.firstName == nil)
    }
}

struct PasswordChangeFormTests {
    @Test func validatesTheForm() {
        let empty = PasswordChangeForm().validate()
        #expect(empty[.currentPassword] == .currentPasswordRequired)
        #expect(empty[.newPassword] == .passwordRule)
        #expect(empty[.confirmPassword] == .confirmNewPasswordRequired)
        let good = "Correct-Horse-9"
        let mismatch = PasswordChangeForm(currentPassword: "x", newPassword: good, confirmPassword: "other").validate()
        #expect(mismatch.fields == [.confirmPassword: .passwordsDoNotMatch])
        #expect(PasswordChangeForm(currentPassword: "x", newPassword: good, confirmPassword: good).validate().isEmpty)
    }

    @Test func mapsServerErrors() {
        #expect(PasswordChangeForm.errors(from: .status(403, message: ""))
            .fields[.currentPassword] == .currentPasswordIncorrect)
        #expect(PasswordChangeForm.errors(from: .status(403, message: "Current password is incorrect"))
            .fields[.currentPassword] == .currentPasswordIncorrect)
        #expect(PasswordChangeForm.errors(from: .status(403, message: "Account is locked"))
            .form == .passwordChangeBlocked)
        #expect(PasswordChangeForm.errors(from: .status(400, message: "Password must not reuse"))
            .fields[.newPassword] == .passwordRefused)
        #expect(PasswordChangeForm.errors(from: .status(502, message: "")).form == .passwordChangeFailed)
    }
}

struct RegistrationFormTests {
    private let valid = RegistrationForm(
        username: " new_reader ",
        displayName: " ",
        emailAddress: " reader@example.com ",
        password: "Correct-Horse-9",
        confirmPassword: "Correct-Horse-9"
    )

    @Test func acceptsAValidForm() {
        #expect(valid.validate().isEmpty)
        #expect(valid.registration == Registration(
            username: "new_reader", password: "Correct-Horse-9", emailAddress: "reader@example.com", displayName: nil
        ))
    }

    @Test func reportsEachField() {
        let errors = RegistrationForm(displayName: "Line\nbreak").validate()
        #expect(errors.fields == [
            .username: .usernameRequired,
            .displayName: .singleLine,
            .emailAddress: .emailRequired,
            .password: .passwordRule,
            .confirmPassword: .confirmPasswordRequired
        ])
        var long = valid
        long.displayName = String(repeating: "x", count: 51)
        #expect(long.validate()[.displayName] == .tooLong(maximum: 50))
        #expect(RegistrationForm(displayName: "Ana\u{200B}").validate()[.displayName] == .invisibleCharacters)
        #expect(RegistrationForm(displayName: "ශ්\u{200D}රී").validate()[.displayName] == nil)
    }

    @Test func mapsServerErrors() {
        #expect(RegistrationForm.errors(from: .status(429, message: "Too many requests")).form == .rateLimited)
        #expect(RegistrationForm.errors(from: .status(409, message: "")).form == .accountConflict)
        #expect(RegistrationForm.errors(from: .status(409, message: "This username is not available."))
            .fields[.username] == .usernameNotAvailable)
        #expect(RegistrationForm.errors(from: .status(400, message: "username must be 3 to 32 characters"))
            .fields[.username] == .usernameRule)
        #expect(RegistrationForm.errors(from: .status(400, message: "emailAddress must be a valid email address"))
            .fields[.emailAddress] == .emailInvalid)
        #expect(RegistrationForm.errors(from: .status(409, message: "Email address already in use"))
            .fields[.emailAddress] == .emailInUse)
        #expect(RegistrationForm.errors(from: .status(400, message: "Password is too common"))
            .fields[.password] == .passwordRefused)
        #expect(RegistrationForm.errors(from: .status(503, message: "down")).form == .registrationFailed)
        #expect(RegistrationForm.errors(from: .unreachable).form == .signUpServiceUnreachable)
        #expect(RegistrationForm.errors(from: .status(400, message: "displayName must not contain control characters"))
            .fields[.displayName] == .invisibleCharacters)
        #expect(RegistrationForm.errors(from: .status(400, message: "Something new")).form == .registrationFailed)
        #expect(FormMessage.refusal("firstName is odd") == .fieldRefused)
    }
}

struct WriterRequestTests {
    @Test func latestRequestDecidesTheState() {
        #expect(WriterRequestState(requests: []) == .none)
        let pendingAfterRejected = [RoleRequest(id: "2", status: .pending), RoleRequest(id: "1", status: .rejected)]
        #expect(WriterRequestState(requests: pendingAfterRejected) == .pending)
        let rejected = [RoleRequest(id: "1", status: .rejected, resolutionReason: " Add samples ")]
        #expect(WriterRequestState(requests: rejected) == .rejected(reason: "Add samples"))
        #expect(WriterRequestState(requests: [RoleRequest(id: "1", status: .approved)]) == .approved)
    }

    @Test func aPendingRequestBlocksAnother() {
        #expect(!WriterRequestState.pending.canRequest)
        #expect(!WriterRequestState.approved.canRequest)
        #expect(WriterRequestState.none.canRequest)
        #expect(WriterRequestState.rejected(reason: nil).canRequest)
    }

    @Test func decodesNumericIDs() throws {
        let json = #"""
            [{"id":12,"username":"ana","requestedRole":"ROLE_EDITOR","evidence":"x","status":"PENDING",
              "resolvedBy":null}]
            """#
        let requests = try JSONDecoder().decode([RoleRequest].self, from: Data(json.utf8))
        #expect(requests == [RoleRequest(id: "12", status: .pending)])
    }
}

struct AccountServiceTests {
    private func service(_ transport: StubTransport, signedIn: Bool = true) async -> AccountService {
        let access = makeAccessToken()
        let tokens = StoredTokens(accessToken: access, refreshToken: "r", expiresAt: nil)
        let store = InMemoryTokenStore(signedIn ? tokens : nil)
        let sessions = SessionManager(configuration: testConfiguration, transport: transport, store: store)
        _ = await sessions.restore()
        return AccountService(configuration: testConfiguration, session: sessions, transport: transport)
    }

    @Test func registersWithoutAToken() async throws {
        let transport = StubTransport { _ in response(200, #"{"username":"new"}"#) }
        try await service(transport, signedIn: false).register(RegistrationForm(
            username: "new",
            emailAddress: "n@example.com",
            password: "Correct-Horse-9",
            confirmPassword: "Correct-Horse-9"
        ).registration)
        let request = try #require(transport.requests.first)
        #expect(request.url?.absoluteString == "http://localhost:8080/public/user/register")
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(jsonBody(request)["username"] as? String == "new")
        #expect(jsonBody(request)["displayName"] == nil)
    }

    @Test func reportsTheRateLimit() async {
        let transport = StubTransport { _ in response(429, #"{"error":"Too many requests"}"#) }
        let accounts = await service(transport, signedIn: false)
        await #expect(throws: APIError.status(429, message: "Too many requests")) {
            try await accounts.register(Registration(username: "a", password: "b", emailAddress: "c", displayName: nil))
        }
    }

    @Test(arguments: [200, 204, 400, 404, 500])
    func passwordResetIsNeutral(status: Int) async {
        let transport = StubTransport { _ in response(status) }
        let result = await service(transport, signedIn: false).requestPasswordReset(username: " someone ")
        #expect(result == .requested)
        #expect(transport.requests.first?.url?.path == "/public/user/someone/reset-password")
    }

    @Test func passwordResetReportsTheRateLimitAndNetwork() async {
        #expect(await service(StubTransport { _ in response(429) }, signedIn: false)
            .requestPasswordReset(username: "someone") == .rateLimited)
        #expect(await service(StubTransport { _ in throw URLError(.timedOut) }, signedIn: false)
            .requestPasswordReset(username: "someone") == .unreachable)
    }

    @Test(arguments: ["..", "a/b?c", "../user/me", "x"])
    func passwordResetSkipsMalformedUsernames(username: String) async {
        let transport = StubTransport { _ in response(200) }
        #expect(await service(transport, signedIn: false).requestPasswordReset(username: username) == .requested)
        #expect(transport.requests.isEmpty)
    }

    @Test func savesTheProfileWithABearerToken() async throws {
        let transport = StubTransport { _ in
            response(200, #"{"username":"ana","displayName":null,"roles":["ROLE_USER"]}"#)
        }
        let account = try await service(transport).update(ProfileUpdate(displayName: .some(nil)))
        #expect(account.displayName == nil)
        let request = try #require(transport.requests.first)
        #expect(request.httpMethod == "PATCH")
        #expect(request.url?.path == "/user/me")
        #expect(request.value(forHTTPHeaderField: "Authorization")?.hasPrefix("Bearer ") == true)
        #expect(jsonBody(request)["displayName"] is NSNull)
    }

    @Test func changesThePassword() async throws {
        let transport = StubTransport { _ in response(204) }
        try await service(transport).changePassword(current: "old", new: "Correct-Horse-9")
        let request = try #require(transport.requests.first)
        #expect(request.httpMethod == "PUT")
        #expect(request.url?.path == "/user/me/password")
        #expect(jsonBody(request) as? [String: String] == ["currentPassword": "old", "newPassword": "Correct-Horse-9"])
    }

    @Test func requestsTheWriterRole() async throws {
        let transport = StubTransport { _ in
            response(200, #"{"id":3,"requestedRole":"ROLE_EDITOR","evidence":"x","status":"PENDING"}"#)
        }
        let request = try await service(transport).requestWriterRole(evidence: "Samples")
        #expect(request.status == .pending)
        let body = jsonBody(transport.requests[0]) as? [String: String]
        #expect(body == ["requestedRole": "ROLE_EDITOR", "evidence": "Samples"])
    }

    @Test func readsAuthErrorMessages() {
        let authError = #"{"message":" Bad ","statusCode":400,"data":{"error":"x"}}"#
        #expect(APIError.message(from: Data(authError.utf8)) == "Bad")
        #expect(APIError.message(from: Data(#"{"statusCode":400,"data":{"error":"Nested"}}"#.utf8)) == "Nested")
        #expect(APIError.message(from: Data(#"{"error":"Too many requests"}"#.utf8)) == "Too many requests")
        #expect(APIError.message(from: Data("plain text".utf8)) == "plain text")
        #expect(APIError.message(from: Data("<html>oops</html>".utf8)).isEmpty)
    }
}
