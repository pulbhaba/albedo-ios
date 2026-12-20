import AlbedoKit
import Foundation
import Observation

/// App-wide state: the configuration, the signed-in session and the selected area.
@MainActor
@Observable
final class AppModel {
    enum State: Equatable {
        /// A stored session whose access token has expired is being renewed.
        case restoring
        case signedOut
        case signedIn(Session)
        /// The build configuration is missing or invalid; the message names the key.
        case misconfigured(String)
    }

    /// Why the signed-out screen is showing, when it was not the user's choice.
    enum SignedOutNotice: Equatable {
        case passwordChanged
        case sessionExpired
        case accountCreated
    }

    /// Only Debug builds, whose Info.plist has the App Transport Security
    /// exception for the local stack, may use plain HTTP endpoints.
    #if DEBUG
    static let requiresHTTPS = false
    #else
    static let requiresHTTPS = true
    #endif

    let configuration: AppConfiguration?
    private(set) var state: State
    private(set) var notice: SignedOutNotice?
    private(set) var signInError: SignInFailure?
    private(set) var isSigningIn = false

    /// The tab on screen.
    var selectedArea: AppArea = .account
    /// An area a link asked for that the account's roles do not allow.
    var forbiddenArea: AppArea?
    /// The screens pushed on the Novels tab (novel pages and the reader).
    var novelsPath: [NovelsRoute] = []
    /// The screens pushed on the Library tab (novel pages and the reader).
    var libraryPath: [NovelsRoute] = []
    /// The screens pushed on the My novels tab (a novel's page, New novel).
    var writerPath: [WriterRoute] = []
    /// The screens pushed on the Admin tab.
    var adminPath: [AdminRoute] = []
    /// Pending writer requests, for the Admin tab's badge.
    private(set) var pendingRequests = PendingRequestCount()
    /// Accounts whose change the service confirmed, for the Users list.
    private(set) var confirmedUsers = ConfirmedChanges<AdminUser>()
    /// Novels whose moderation the service confirmed, for the Novels list.
    private(set) var confirmedNovels = ConfirmedChanges<ModeratedNovel>()

    private(set) var sessions: SessionManager?
    private(set) var accounts: AccountService?
    private(set) var novels: NovelsService?
    private(set) var manuscripts: ManuscriptsService?
    private(set) var admin: AdminService?
    private(set) var moderation: ModerationService?
    /// The filters the catalog starts with.
    let initialCatalogFilters: CatalogFilters
    /// Whether the next sign-in must show the hosted login form.
    let loginPrompt: LoginPrompt
    private var changesTask: Task<Void, Never>?

    init(
        infoDictionary: [String: Any],
        requiresHTTPS: Bool = AppModel.requiresHTTPS,
        services: Services = .live
    ) {
        initialCatalogFilters = services.initialCatalogFilters
        let loginPrompt = LoginPrompt(defaults: services.defaults)
        self.loginPrompt = loginPrompt
        let configuration: AppConfiguration
        do {
            configuration = try AppConfiguration(infoDictionary: infoDictionary, requiresHTTPS: requiresHTTPS)
        } catch {
            self.configuration = nil
            state = .misconfigured(error.description)
            return
        }
        self.configuration = configuration
        let sessions = SessionManager(
            configuration: configuration,
            transport: services.transport,
            store: services.store
        ) {
            // Every end of a session, including a stored session that cannot
            // be used at launch, asks for the login form at the next sign-in.
            // The flag is written before the tokens are cleared.
            loginPrompt.require()
        }
        self.sessions = sessions
        accounts = AccountService(configuration: configuration, session: sessions, transport: services.transport)
        novels = NovelsService(configuration: configuration, session: sessions)
        manuscripts = ManuscriptsService(configuration: configuration, session: sessions)
        admin = AdminService(configuration: configuration, session: sessions)
        moderation = ModerationService(configuration: configuration, session: sessions)
        if let session = sessions.initialSession, sessions.initialSessionNeedsRefresh {
            state = .restoring
            Task { await self.renewRestoredSession(session) }
        } else if let session = sessions.initialSession {
            state = .signedIn(session)
            selectedArea = AppArea.start(for: session.roles)
        } else {
            state = .signedOut
        }
        if let area = services.initialArea {
            open(area)
        }
        openInitialScreens(services)
        changesTask = Task { [weak self, changes = sessions.changes] in
            for await change in changes {
                self?.apply(change)
            }
        }
    }

    var session: Session? {
        if case .signedIn(let session) = state { return session }
        return nil
    }

    var allowedAreas: [AppArea] {
        AppArea.allowed(for: session?.roles ?? [])
    }

    // MARK: Sign-in

    enum SignInFailure: Equatable {
        case failed
        case unreachable
    }

    /// Opens the hosted sign-in page and finishes the PKCE sign-in.
    func signIn(using authenticator: some WebAuthenticator) async {
        guard let configuration, let sessions, !isSigningIn else { return }
        isSigningIn = true
        signInError = nil
        defer { isSigningIn = false }
        // After a sign-out the hosted page asks for the account again, so a
        // different account can sign in (the web session is ephemeral too).
        let request = loginPrompt.authorizationRequest(configuration: configuration)
        do {
            let callback = try await authenticator.authenticate(
                url: request.url,
                callbackScheme: configuration.oauthRedirectScheme
            )
            let session = try await sessions.completeSignIn(request, callback: callback)
            loginPrompt.satisfied()
            notice = nil
            signedIn(session)
        } catch is CancellationError {
            // The user closed the sign-in sheet.
        } catch SignInError.tokenRequestFailed(.unreachable) {
            signInError = .unreachable
        } catch {
            signInError = .failed
        }
    }

    /// After sign-up the user signs in on the hosted page with the new account.
    func accountCreated() {
        notice = .accountCreated
    }

    func signOut(reason: SessionEnd = .signedOut) async {
        loginPrompt.require()
        await sessions?.signOut(reason: reason)
    }

    /// Renews the token now so new roles and the pen name show at once.
    @discardableResult
    func refreshSession() async throws -> Session {
        guard let sessions else { throw APIError.signedOut }
        let session = try await sessions.refresh()
        signedIn(session)
        return session
    }

    /// Renews an expired stored session before showing it. A rejected refresh
    /// token ends it; without a network the stored session is shown and
    /// renewed on the next request.
    private func renewRestoredSession(_ restored: Session) async {
        guard let sessions else { return }
        do {
            signedIn(try await sessions.refresh())
        } catch APIError.signedOut {
            state = .signedOut
            notice = .sessionExpired
        } catch {
            signedIn(restored)
        }
    }

    // MARK: Navigation

    /// Selects `area`, or shows the forbidden state when the roles do not allow it.
    func open(_ area: AppArea) {
        guard let session else { return }
        if area.isAllowed(for: session.roles) {
            forbiddenArea = nil
            selectedArea = area
        } else {
            forbiddenArea = area
        }
    }

    /// The pushed screens of the Novels or Library tab.
    func path(in stack: NovelsStack) -> [NovelsRoute] {
        switch stack {
        case .novels: novelsPath
        case .library: libraryPath
        }
    }

    func setPath(_ path: [NovelsRoute], in stack: NovelsStack) {
        switch stack {
        case .novels: novelsPath = path
        case .library: libraryPath = path
        }
    }

    /// Shows the catalog from a screen on `stack` (a missing novel, an empty
    /// library); that stack goes back to its first screen.
    func browseNovels(from stack: NovelsStack) {
        setPath([], in: stack)
        novelsPath = []
        open(.novels)
    }

    /// Shows a published novel as readers see it (needs `ROLE_USER`).
    func openAsReader(novelId: String) {
        guard let session, AppArea.novels.isAllowed(for: session.roles) else { return }
        novelsPath = [.novel(id: novelId)]
        open(.novels)
    }

    /// Handles a link such as `org.akbo.albedo.novels:/open/admin`.
    func handle(_ url: URL) {
        guard let configuration,
              let area = AppArea.linked(from: url, scheme: configuration.oauthRedirectScheme)
        else { return }
        open(area)
    }

    // MARK: Session changes

    private func signedIn(_ session: Session) {
        let wasSignedIn = self.session != nil
        // Unpublished covers of another account never stay in memory.
        if self.session?.username != session.username {
            OwnerCoverCache.removeAll()
            pendingRequests.reset()
        }
        state = .signedIn(session)
        if !wasSignedIn || !selectedArea.isAllowed(for: session.roles) {
            selectedArea = AppArea.start(for: session.roles)
        }
        // Reader screens need `ROLE_USER`; drop them when the role is gone.
        if !AppArea.novels.isAllowed(for: session.roles) {
            novelsPath = []
            libraryPath = []
        }
        // Writer screens need `ROLE_EDITOR`.
        if !AppArea.myNovels.isAllowed(for: session.roles) {
            writerPath = []
        }
        // Administration screens need `ROLE_ADMIN`.
        if !AppArea.admin.isAllowed(for: session.roles) {
            adminPath = []
            confirmedUsers.removeAll()
            confirmedNovels.removeAll()
            pendingRequests.reset()
        }
    }

    private func apply(_ change: SessionChange) {
        switch change {
        case .updated(let session):
            signedIn(session)
        case .ended(let reason):
            state = .signedOut
            OwnerCoverCache.removeAll()
            forbiddenArea = nil
            novelsPath = []
            libraryPath = []
            writerPath = []
            adminPath = []
            confirmedUsers.removeAll()
            confirmedNovels.removeAll()
            pendingRequests.reset()
            switch reason {
            case .signedOut: notice = nil
            case .expired: notice = .sessionExpired
            case .passwordChanged: notice = .passwordChanged
            }
        }
    }
}

extension AppModel {
    /// What the app talks to: the network and the Keychain, or Debug fixtures.
    struct Services {
        var transport: any HTTPTransport
        var store: any TokenStore
        /// An area to open at launch (Debug fixtures for screenshots).
        var initialArea: AppArea?
        /// Novel screens to open at launch (Debug fixtures for screenshots).
        var initialNovelsPath: [NovelsRoute] = []
        /// Library screens to open at launch (Debug fixtures for screenshots).
        var initialLibraryPath: [NovelsRoute] = []
        /// My novels screens to open at launch (Debug fixtures for screenshots).
        var initialWriterPath: [WriterRoute] = []
        /// Admin screens to open at launch (Debug fixtures for screenshots).
        var initialAdminPath: [AdminRoute] = []
        /// Catalog filters at launch (Debug fixtures for screenshots).
        var initialCatalogFilters = CatalogFilters()
        /// Where small preferences live, such as the sign-in prompt flag.
        var defaults = UserDefaults.standard

        static var live: Services {
            #if DEBUG
            if let fixture = Fixtures.services(environment: ProcessInfo.processInfo.environment) {
                return fixture
            }
            #endif
            let keychain = KeychainTokenStore()
            keychain.clearOnFirstLaunch()
            return Services(transport: URLSessionTransport(), store: keychain)
        }
    }
}

extension AppModel {
    // MARK: Admin

    /// Loads the number of pending writer requests for the Admin tab. A
    /// failed count keeps the last known one.
    func refreshPendingRequests() async {
        guard let admin, let session, AppArea.admin.isAllowed(for: session.roles) else { return }
        let request = pendingRequests.load()
        do {
            let requests = try await admin.writerRequests(status: .pending)
            guard self.session?.username == session.username else { return }
            pendingRequests.receive(requests, for: request)
        } catch {
            // The badge keeps the last known number.
        }
    }

    /// An account screen's change was confirmed. Granting Writer also
    /// approves the account's pending writer requests on the service.
    func adminUserChanged(_ user: AdminUser, change: UserChange) {
        confirmedUsers.record(user)
        if case .role = change {
            Task { await refreshPendingRequests() }
        }
    }

    /// A novel's screen shows it as the service now has it.
    func moderatedNovelChanged(_ novel: ModeratedNovel) {
        confirmedNovels.record(novel)
    }

    /// The Pending list just loaded with `count` requests.
    func pendingRequestsLoaded(_ count: Int) {
        pendingRequests.set(count)
    }

    // MARK: Launch

    /// The screens Debug fixtures open at launch, on the tabs the roles allow.
    private func openInitialScreens(_ services: Services) {
        guard let roles = session?.roles else { return }
        if AppArea.novels.isAllowed(for: roles) {
            novelsPath = services.initialNovelsPath
            libraryPath = services.initialLibraryPath
        }
        if AppArea.myNovels.isAllowed(for: roles) {
            writerPath = services.initialWriterPath
        }
        if AppArea.admin.isAllowed(for: roles) {
            adminPath = services.initialAdminPath
        }
    }
}
