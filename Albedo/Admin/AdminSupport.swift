import AlbedoKit
import SwiftUI

/// A screen pushed on the Admin tab.
enum AdminRoute: Hashable {
    case users
    case user(username: String)
    case writerRequests
    case novels
    case novel(id: String)
    case chapter(novelId: String, chapterId: String)
    case genres
}

extension AdminRoute {
    /// The symbol of a section on the Admin home.
    var systemImage: String {
        switch self {
        case .users, .user: "person.2"
        case .writerRequests: "pencil.and.outline"
        case .novels, .novel, .chapter: "books.vertical"
        case .genres: "tag"
        }
    }
}

extension View {
    /// The administration screens, pushed on the Admin tab.
    func adminDestinations(model: AppModel) -> some View {
        navigationDestination(for: AdminRoute.self) { route in
            switch route {
            case .users:
                AdminUsersView(model: model)
            case .user(let username):
                AdminUserView(model: model, username: username)
            case .writerRequests:
                WriterRequestsView(model: model)
            case .novels:
                AdminNovelsView(model: model)
            case .novel(let id):
                AdminNovelView(model: model, novelId: id)
            case .chapter(let novelId, let chapterId):
                AdminChapterView(model: model, novelId: novelId, chapterId: chapterId)
            case .genres:
                AdminGenresView(model: model)
            }
        }
    }
}

extension Role {
    /// What the role allows, as the user screen explains it.
    var grants: String {
        switch self {
        case .user:
            String(localized: "Browse the catalog, read published chapters, and keep a library.")
        case .editor:
            String(localized: """
                Create novels and write, publish, and edit their own chapters. \
                Does not include reading other novels.
                """)
        case .admin:
            String(localized: """
                Manage accounts, roles, writer requests, novels and genres. \
                Does not include reading or writing.
                """)
        }
    }

    var color: Color {
        switch self {
        case .user: Color.Theme.link
        case .editor: Color.Theme.success
        case .admin: Color.Theme.warning
        }
    }
}

extension RoleRequest.Status {
    var label: String {
        switch self {
        case .pending: String(localized: "Pending")
        case .approved: String(localized: "Approved")
        case .rejected: String(localized: "Rejected")
        }
    }

    var color: Color {
        switch self {
        case .pending: Color.Theme.warning
        case .approved: Color.Theme.success
        case .rejected: Color.Theme.error
        }
    }
}

extension ContentError {
    /// The message for an administration screen: `403` means the role was
    /// revoked, `404` that the item is gone.
    var adminMessage: String {
        switch self {
        case .forbidden:
            String(localized: "Your account no longer has administrator access. Sign in again if your roles changed.")
        case .notFound:
            String(localized: "This item no longer exists. Go back and reload the list.")
        case .server(let status, _) where status >= 500:
            String(localized: "Something went wrong on the server. Try again in a moment.")
        case .server:
            // The service's own text is English only; say what happened in the app's language.
            String(localized: "The service refused this change. Reload and try again.")
        default:
            message
        }
    }
}

enum AdminFormat {
    /// A date and time in the user's locale, or `nil` without a valid time.
    static func dateTime(_ value: String?) -> String? {
        ServiceTime.parse(value).map { WriterFormat.style($0, date: .abbreviated, time: .shortened) }
    }

    /// "Showing 20 of 42".
    static func showing(_ shown: Int, of total: Int) -> String {
        String(localized: "Showing \(shown) of \(total)", locale: .app)
    }
}

/// The roles of an account as small badges, or "No roles".
struct RoleBadges: View {
    let roles: [Role]

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) { badges }
            VStack(alignment: .leading, spacing: 4) { badges }
        }
    }

    @ViewBuilder private var badges: some View {
        if roles.isEmpty {
            BadgeView(text: String(localized: "No roles"), color: Color.Theme.textSecondary)
        }
        ForEach(roles, id: \.self) { role in
            BadgeView(text: role.label, color: role.color)
        }
    }
}

/// A row on the Admin home and similar lists: an icon, a title, a line of
/// explanation and an optional count.
struct AdminSectionRow: View {
    let systemImage: String
    let title: String
    let detail: String
    var pending: Int?

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: systemImage)
                .font(.app(.title3))
                .foregroundStyle(Color.Theme.link)
                .frame(width: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(verbatim: title)
                        .font(.app(.headline))
                        .foregroundStyle(Color.Theme.textPrimary)
                    if let pending, pending > 0 {
                        BadgeView(text: pending.formatted(.number.locale(.app)), color: Color.Theme.warning)
                    }
                }
                Text(verbatim: detail)
                    .font(.app(.subheadline))
                    .foregroundStyle(Color.Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.app(.footnote, weight: .semibold))
                .foregroundStyle(Color.Theme.textSecondary)
                .padding(.top, 4)
                .accessibilityHidden(true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.Theme.surface, in: RoundedRectangle(cornerRadius: ThemeTokens.cornerRadius))
        .contentShape(Rectangle())
    }
}

/// A label and a value in a details card.
struct AdminDetailRow: View {
    let label: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: label)
                .font(.app(.caption, weight: .semibold))
                .foregroundStyle(Color.Theme.textSecondary)
            Text(verbatim: value)
                .font(.app(.subheadline))
                .foregroundStyle(Color.Theme.textPrimary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// A capsule menu for a list filter.
struct AdminFilterMenu<Content: View>: View {
    let title: String
    let active: Bool
    let identifier: String
    @ViewBuilder let content: Content

    var body: some View {
        Menu {
            content
        } label: {
            HStack(spacing: 4) {
                Text(verbatim: title).lineLimit(1)
                Image(systemName: "chevron.down").font(.app(.caption2, weight: .semibold))
            }
            .font(.app(.subheadline, weight: .medium))
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .foregroundStyle(active ? Color.Theme.textPrimary : Color.Theme.textSecondary)
            .background(active ? Color.Theme.primary.opacity(0.25) : Color.Theme.surface, in: Capsule())
            .overlay(Capsule().stroke(active ? Color.Theme.primary : Color.Theme.border, lineWidth: 1))
        }
        .accessibilityIdentifier(identifier)
    }
}

/// "Load more" under a paged list: a spinner while it loads, the error with
/// Try again when it failed.
struct AdminListFooter: View {
    let isLoading: Bool
    let error: ContentError?
    let hasMore: Bool
    let loadMore: () -> Void

    var body: some View {
        Group {
            if let error {
                VStack(spacing: 8) {
                    Text(verbatim: error.adminMessage)
                        .font(.app(.footnote))
                        .foregroundStyle(Color.Theme.error)
                        .multilineTextAlignment(.center)
                    Button("Try again", action: loadMore)
                        .foregroundStyle(Color.Theme.link)
                        .accessibilityIdentifier("admin.loadMore.retry")
                }
            } else if isLoading {
                ProgressView()
            } else if hasMore {
                Button("Load more", action: loadMore)
                    .foregroundStyle(Color.Theme.link)
                    .accessibilityIdentifier("admin.loadMore")
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
    }
}
