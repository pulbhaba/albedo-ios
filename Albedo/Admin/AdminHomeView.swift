import AlbedoKit
import SwiftUI

/// Admin: the administration sections, with the number of pending writer requests.
struct AdminHomeView: View {
    let model: AppModel

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                Text("""
                    Manage accounts, writer requests, published novels and genres. \
                    Administration does not include reading or writing.
                    """)
                    .font(.app(.subheadline))
                    .foregroundStyle(Color.Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                section(
                    .users,
                    title: String(localized: "Users"),
                    detail: String(localized: "Find accounts, change their roles, or disable them.")
                )
                section(
                    .writerRequests,
                    title: String(localized: "Writer requests"),
                    detail: String(localized: "Approve or reject readers who asked to write."),
                    count: model.pendingRequests.count
                )
                section(
                    .novels,
                    title: String(localized: "Novels"),
                    detail: String(localized: """
                        Search published novels, read their chapters, take them down or restore them.
                        """)
                )
                section(
                    .genres,
                    title: String(localized: "Genres"),
                    detail: String(localized: "Add, rename, retire or bring back the genres writers choose from.")
                )
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
        }
        .refreshable { await model.refreshPendingRequests() }
        // Every return to Admin home loads the pending count again.
        .task { await model.refreshPendingRequests() }
        .adminDestinations(model: model)
    }

    private func section(
        _ route: AdminRoute,
        title: String,
        detail: String,
        count: Int? = nil
    ) -> some View {
        NavigationLink(value: route) {
            AdminSectionRow(systemImage: route.systemImage, title: title, detail: detail, pending: count)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: title))
        .accessibilityValue(Text(verbatim: count.map { AdminText.pending($0) } ?? ""))
        .accessibilityHint(Text(verbatim: detail))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("admin.section.\(String(describing: route))")
    }
}

enum AdminText {
    /// "3 pending writer requests".
    static func pending(_ count: Int) -> String {
        String(localized: "\(count) pending writer requests", locale: .app)
    }
}
