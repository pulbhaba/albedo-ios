import AlbedoKit
import SwiftUI

/// The signed-in account: profile, pen name, password and sign-out.
struct AccountView: View {
    let model: AppModel

    @State private var account: MyAccount?
    @State private var loadFailed = false
    @State private var profile = ProfileForm()
    @State private var profileErrors = FormErrors<ProfileForm.Field>()
    @State private var profileSaved = false
    @State private var isSavingProfile = false
    @State private var password = PasswordChangeForm()
    @State private var passwordErrors = FormErrors<PasswordChangeForm.Field>()
    @State private var isChangingPassword = false
    @State private var isSigningOut = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if let account {
                    summary(account)
                    profileCard(account)
                    passwordCard
                } else if loadFailed {
                    NoticeView(
                        tone: .error,
                        title: String(localized: "Could not load your account"),
                        message: String(localized: """
                            The account service did not answer. \
                            Check your connection and try again.
                            """)
                    )
                    Button("Try again") { Task { await load() } }
                        .buttonStyle(PrimaryButtonStyle())
                } else {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .padding(.top, 40)
                }
                Button(role: .destructive) {
                    Task {
                        isSigningOut = true
                        await model.signOut()
                    }
                } label: {
                    Text("Sign out")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
                .disabled(isSigningOut)
                .foregroundStyle(Color.Theme.error)
                .accessibilityIdentifier("account.signOut")
            }
            .padding(20)
        }
        .task { await load() }
        .refreshable { await load() }
    }

    // MARK: Sections

    private func summary(_ account: MyAccount) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 4) {
                Text("Username").font(.app(.footnote)).foregroundStyle(Color.Theme.textSecondary)
                Text(verbatim: account.username)
                    .font(.app(.headline))
                    .foregroundStyle(Color.Theme.textPrimary)
                    .accessibilityIdentifier("account.username")
                Text("Used to sign in; cannot be changed.")
                    .font(.app(.caption))
                    .foregroundStyle(Color.Theme.textSecondary)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Roles").font(.app(.footnote)).foregroundStyle(Color.Theme.textSecondary)
                let roles = account.roles.compactMap(Role.init(rawValue:)).sorted()
                if roles.isEmpty {
                    Text("No roles").foregroundStyle(Color.Theme.textSecondary)
                } else {
                    HStack {
                        ForEach(roles, id: \.self) { role in
                            Text(verbatim: role.label)
                                .font(.app(.caption, weight: .medium))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(Color.Theme.raisedSurface, in: Capsule())
                                .foregroundStyle(Color.Theme.textPrimary)
                        }
                    }
                }
            }
            if let since = account.memberSince {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Member since").font(.app(.footnote)).foregroundStyle(Color.Theme.textSecondary)
                    Text(since, format: Self.memberSinceFormat)
                        .foregroundStyle(Color.Theme.textPrimary)
                }
            }
        }
    }

    private func profileCard(_ account: MyAccount) -> some View {
        Card {
            Text("Profile").font(.app(.title3, weight: .semibold)).foregroundStyle(Color.Theme.textPrimary)
            if profileSaved {
                NoticeView(tone: .success, message: String(localized: "Your profile is saved."))
            }
            if let message = profileErrors.form {
                NoticeView(tone: .error, message: message.text)
            }
            profileFields
            profileActions(account)
        }
    }

    @ViewBuilder private var profileFields: some View {
        LabeledField(
            label: String(localized: "Pen name (optional)"),
            text: $profile.displayName,
            hint: String(localized: """
                Shown as the author name on your novels. Up to 50 characters; leave empty to use your username.
                """),
            error: profileErrors[.displayName],
            identifier: "account.displayName"
        )
        LabeledField(
            label: String(localized: "First name (optional)"),
            text: $profile.firstName,
            error: profileErrors[.firstName],
            identifier: "account.firstName"
        )
        LabeledField(
            label: String(localized: "Last name (optional)"),
            text: $profile.lastName,
            error: profileErrors[.lastName],
            identifier: "account.lastName"
        )
        LabeledField(
            label: String(localized: "Email address"),
            text: $profile.emailAddress,
            kind: .email,
            error: profileErrors[.emailAddress],
            identifier: "account.email"
        )
    }

    @ViewBuilder private func profileActions(_ account: MyAccount) -> some View {
        let hasChanges = !profile.update(from: account).isEmpty
        Button {
            Task { await saveProfile(account) }
        } label: {
            isSavingProfile ? Text("Saving…") : Text("Save profile")
        }
        .buttonStyle(PrimaryButtonStyle())
        .disabled(!hasChanges || isSavingProfile)
        .accessibilityIdentifier("account.saveProfile")
        if hasChanges, !isSavingProfile {
            Button("Discard changes") {
                profile = ProfileForm(account: account)
                profileErrors = FormErrors()
            }
            .foregroundStyle(Color.Theme.link)
        }
    }

    private var passwordCard: some View {
        Card {
            Text("Password").font(.app(.title3, weight: .semibold)).foregroundStyle(Color.Theme.textPrimary)
            Text("""
                Changing your password signs you out on every device, including this one. You then sign in again \
                with the new password.
                """)
                .font(.app(.subheadline))
                .foregroundStyle(Color.Theme.textSecondary)
            if let message = passwordErrors.form {
                NoticeView(tone: .error, message: message.text)
            }
            LabeledField(
                label: String(localized: "Current password"),
                text: $password.currentPassword,
                kind: .password,
                error: passwordErrors[.currentPassword],
                identifier: "account.currentPassword"
            )
            LabeledField(
                label: String(localized: "New password"),
                text: $password.newPassword,
                kind: .newPassword,
                hint: FormMessage.passwordRule.text,
                error: passwordErrors[.newPassword],
                identifier: "account.newPassword"
            )
            LabeledField(
                label: String(localized: "Confirm new password"),
                text: $password.confirmPassword,
                kind: .newPassword,
                error: passwordErrors[.confirmPassword],
                identifier: "account.confirmPassword"
            )
            Button {
                Task { await changePassword() }
            } label: {
                isChangingPassword ? Text("Changing password…") : Text("Change password")
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(isChangingPassword)
            .accessibilityIdentifier("account.changePassword")
        }
    }

    // MARK: Actions

    private static let memberSinceFormat: Date.FormatStyle = {
        var style = Date.FormatStyle(date: .long, time: .omitted, locale: .app)
        style.timeZone = TimeZone(identifier: "UTC") ?? .current
        return style
    }()

    private func load() async {
        guard let accounts = model.accounts else { return }
        do {
            let loaded = try await accounts.myAccount()
            account = loaded
            profile = ProfileForm(account: loaded)
            loadFailed = false
        } catch {
            loadFailed = account == nil
        }
    }

    private func saveProfile(_ account: MyAccount) async {
        guard let accounts = model.accounts, !isSavingProfile else { return }
        profileSaved = false
        profileErrors = profile.validate()
        let update = profile.update(from: account)
        guard profileErrors.isEmpty, !update.isEmpty else { return }
        isSavingProfile = true
        defer { isSavingProfile = false }
        do {
            let saved = try await accounts.update(update)
            self.account = saved
            profile = ProfileForm(account: saved)
            profileSaved = true
            if update.displayName != nil {
                // The pen name travels in the token's `name` claim.
                _ = try? await model.refreshSession()
            }
        } catch {
            profileErrors = ProfileForm.errors(from: error)
        }
    }

    private func changePassword() async {
        guard let accounts = model.accounts, !isChangingPassword else { return }
        passwordErrors = password.validate()
        guard passwordErrors.isEmpty else { return }
        isChangingPassword = true
        defer { isChangingPassword = false }
        do {
            try await accounts.changePassword(current: password.currentPassword, new: password.newPassword)
            // Every refresh token is now revoked: sign out at once.
            await model.signOut(reason: .passwordChanged)
        } catch {
            passwordErrors = PasswordChangeForm.errors(from: error)
        }
    }
}
