import AlbedoKit
import SwiftUI

/// The signed-in app: one tab per area the account's roles allow.
struct MainView: View {
    @Bindable var model: AppModel
    let session: Session
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        TabView(selection: $model.selectedArea) {
            ForEach(AppArea.allowed(for: session.roles)) { area in
                Group {
                    if area == .novels {
                        NavigationStack(path: $model.novelsPath) {
                            AreaScreen(model: model, session: session, area: area)
                        }
                    } else if area == .library {
                        NavigationStack(path: $model.libraryPath) {
                            AreaScreen(model: model, session: session, area: area)
                        }
                    } else if area == .myNovels {
                        NavigationStack(path: $model.writerPath) {
                            AreaScreen(model: model, session: session, area: area)
                        }
                    } else if area == .admin {
                        NavigationStack(path: $model.adminPath) {
                            AreaScreen(model: model, session: session, area: area)
                        }
                    } else {
                        NavigationStack {
                            AreaScreen(model: model, session: session, area: area)
                        }
                    }
                }
                .tabItem { Label(area.title, systemImage: area.systemImage) }
                .badge(area == .admin ? model.pendingRequests.count ?? 0 : 0)
                .tag(area)
                .accessibilityIdentifier("tab.\(area.rawValue)")
            }
        }
        .tint(Color.Theme.link)
        // The Admin tab's count of pending writer requests, for each signed-in admin.
        .task(id: AppArea.admin.isAllowed(for: session.roles) ? session.username : "") {
            await model.refreshPendingRequests()
        }
        // New writer requests show when the app comes back to the foreground.
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await model.refreshPendingRequests() } }
        }
        .sheet(item: $model.forbiddenArea) { area in
            NavigationStack {
                ForbiddenView(area: area) {
                    model.forbiddenArea = nil
                    model.selectedArea = AppArea.start(for: session.roles)
                }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Close") { model.forbiddenArea = nil }
                    }
                }
            }
        }
    }
}

/// One area's screen. An account without the role for it sees the forbidden
/// state instead, never the screen.
struct AreaScreen: View {
    let model: AppModel
    let session: Session
    let area: AppArea

    var body: some View {
        Group {
            if !area.isAllowed(for: session.roles) {
                ForbiddenView(area: area) {
                    model.selectedArea = AppArea.start(for: session.roles)
                }
            } else {
                switch area {
                case .account:
                    AccountView(model: model)
                case .becomeWriter:
                    BecomeWriterView(model: model)
                case .novels:
                    CatalogView(model: model)
                case .library:
                    LibraryView(model: model)
                case .myNovels:
                    WriterHomeView(model: model)
                case .admin:
                    AdminHomeView(model: model)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.Theme.background)
        .navigationTitle(Text(verbatim: area.title))
    }
}

/// Shown for an area whose role the account does not have.
struct ForbiddenView: View {
    let area: AppArea
    let goHome: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label("This page needs a different role", systemImage: "lock")
                .appFont(.title2, weight: .bold)
                .foregroundStyle(Color.Theme.textPrimary)
        } description: {
            Text("""
                Reading, writing, and administration are separate permissions. \
                Ask an administrator if you need access.
                """)
                .appFont(.subheadline)
                .foregroundStyle(Color.Theme.textSecondary)
        } actions: {
            Button("Go to your home page", action: goHome)
                .buttonStyle(PrimaryButtonStyle())
                .accessibilityIdentifier("forbidden.home")
        }
        .background(Color.Theme.background)
        .accessibilityIdentifier("forbidden.\(area.rawValue)")
    }
}
