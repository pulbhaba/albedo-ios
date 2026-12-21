import AlbedoKit
import SwiftUI

/// The username, name and status badges.
struct AdminUserHeader: View {
    let user: AdminUser

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: user.username)
                .font(.app(.title2, weight: .semibold))
                .foregroundStyle(Color.Theme.textPrimary)
                .accessibilityAddTraits(.isHeader)
            if let name = user.name {
                Text(verbatim: name)
                    .font(.app(.subheadline))
                    .foregroundStyle(Color.Theme.textSecondary)
            }
            HStack(spacing: 6) {
                BadgeView(
                    text: user.enabled ? String(localized: "Enabled") : String(localized: "Disabled"),
                    color: user.enabled ? Color.Theme.success : Color.Theme.error
                )
                if user.locked {
                    BadgeView(text: String(localized: "Locked"), color: Color.Theme.warning)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Email, names and times.
struct AdminUserDetails: View {
    let user: AdminUser

    var body: some View {
        Card {
            Text("Details")
                .font(.app(.headline))
                .foregroundStyle(Color.Theme.textPrimary)
                .accessibilityAddTraits(.isHeader)
            AdminDetailRow(label: String(localized: "Email"), value: user.emailAddress ?? "—")
            AdminDetailRow(label: String(localized: "Pen name"), value: user.displayName ?? "—")
            AdminDetailRow(label: String(localized: "Name"), value: user.fullName ?? "—")
            AdminDetailRow(label: String(localized: "Created"), value: AdminFormat.dateTime(user.createdTime) ?? "—")
            AdminDetailRow(
                label: String(localized: "Last updated"),
                value: AdminFormat.dateTime(user.lastUpdatedTime) ?? "—"
            )
        }
    }
}
