import AlbedoKit
import SwiftUI

/// A labelled text field with an optional hint and field error.
struct LabeledField: View {
    enum Kind {
        case text
        case email
        case username
        case newPassword
        case password
    }

    let label: String
    @Binding var text: String
    var kind: Kind = .text
    var hint: String?
    var error: FormMessage?
    var identifier: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: label)
                .font(.app(.subheadline, weight: .medium))
                .foregroundStyle(Color.Theme.textPrimary)
            input
                .padding(12)
                .background(Color.Theme.raisedSurface, in: RoundedRectangle(cornerRadius: 10))
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .stroke(error == nil ? Color.Theme.border : Color.Theme.error, lineWidth: 1)
                )
                .foregroundStyle(Color.Theme.textPrimary)
                .accessibilityIdentifier(identifier)
            if let error {
                Text(verbatim: error.text)
                    .font(.app(.footnote))
                    .foregroundStyle(Color.Theme.error)
                    .accessibilityIdentifier("\(identifier).error")
            } else if let hint {
                Text(verbatim: hint)
                    .font(.app(.footnote))
                    .foregroundStyle(Color.Theme.textSecondary)
            }
        }
    }

    @ViewBuilder private var input: some View {
        switch kind {
        case .password, .newPassword:
            SecureField(text: $text) { Text(verbatim: label) }
                .textContentType(kind == .password ? .password : .newPassword)
        case .email:
            TextField(text: $text) { Text(verbatim: label) }
                .textContentType(.emailAddress)
                .keyboardType(.emailAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
        case .username:
            TextField(text: $text) { Text(verbatim: label) }
                .textContentType(.username)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
        case .text:
            TextField(text: $text) { Text(verbatim: label) }
        }
    }
}

/// A coloured message box for form-level errors and notices.
struct NoticeView: View {
    enum Tone {
        case error, success, info, warning

        var color: Color {
            switch self {
            case .error: Color.Theme.error
            case .success: Color.Theme.success
            case .info: Color.Theme.link
            case .warning: Color.Theme.warning
            }
        }
    }

    let tone: Tone
    var title: String?
    let message: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let title {
                Text(verbatim: title)
                    .font(.app(.subheadline, weight: .semibold))
                    .foregroundStyle(tone.color)
            }
            Text(verbatim: message)
                .font(.app(.subheadline))
                .foregroundStyle(Color.Theme.textPrimary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(tone.color.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(tone.color.opacity(0.5), lineWidth: 1))
    }
}

/// The filled blue button of primary actions.
struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.app(.headline))
            .padding(.horizontal, 20)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .foregroundStyle(Color.Theme.textPrimary)
            .background(
                configuration.isPressed ? Color.Theme.primaryPressed : Color.Theme.primary,
                in: RoundedRectangle(cornerRadius: ThemeTokens.cornerRadius)
            )
            .opacity(isEnabled ? 1 : 0.6)
    }
}

/// A rounded card on the surface colour.
struct Card<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color.Theme.surface, in: RoundedRectangle(cornerRadius: ThemeTokens.cornerRadius))
    }
}
