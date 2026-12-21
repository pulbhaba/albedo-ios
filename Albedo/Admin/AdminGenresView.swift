import AlbedoKit
import Observation
import SwiftUI

/// The genre list's state; the rules live in `GenresState`. Changes are not
/// tied to the screen, so leaving never cancels one.
@MainActor
@Observable
final class AdminGenresModel {
    private(set) var state = GenresState()
    private let service: ModerationService?

    init(service: ModerationService?) {
        self.service = service
    }

    /// Loads the genres; the list stays until the answer arrives, and an
    /// answer that may predate a confirmed change is loaded again.
    func load() async {
        guard let service else { return }
        for _ in 0..<3 {
            let request = state.load()
            do throws(ModerationRequestError) {
                let genres = try await service.genres()
                guard !Task.isCancelled else { return state.cancel(request) }
                if state.receive(genres, for: request) != .loadAgain { return }
            } catch {
                if Task.isCancelled {
                    state.cancel(request)
                } else {
                    state.fail(error.error, for: request)
                }
                return
            }
        }
    }

    func editName(_ name: String) { state.editName(name) }
    func editSlug(_ slug: String) { state.editSlug(slug) }
    func startRename(_ slug: String) { state.startRename(slug) }
    func editRename(_ name: String) { state.editRename(name) }
    func cancelRename() { state.cancelRename() }
    func dismissRetire() { state.dismissRetire() }
    func doneShown() { state.doneShown() }

    func add() {
        guard let service, let genre = state.add() else { return }
        Task {
            do throws(ModerationRequestError) {
                let added = try await service.createGenre(slug: genre.slug, name: genre.name)
                if state.added(added) { await load() }
                announceDone()
            } catch {
                if error.error == .signedOut {
                    state.addCancelled()
                } else {
                    if state.addFailed(error, slug: genre.slug, name: genre.name) { await load() }
                }
            }
        }
    }

    func saveRename() {
        if let change = state.saveRename() { send(change) }
    }

    func setRetired(_ slug: String, retired: Bool) {
        if let change = state.setRetired(slug, retired: retired) { send(change) }
    }

    func confirmRetire() {
        if let change = state.confirmRetire() { send(change) }
    }

    private func send(_ change: GenreChange) {
        guard let service else { return }
        Task {
            do throws(ModerationRequestError) {
                let genre = try await service.updateGenre(slug: change.slug, name: change.name, retired: change.retired)
                state.changed(change, genre: genre)
                announceDone()
            } catch {
                if error.error == .signedOut {
                    state.changeCancelled(change)
                } else if state.changeFailed(change, error: error) {
                    await load()
                }
            }
        }
    }

    private func announceDone() {
        if let done = state.done { AccessibilityNotification.Announcement(done.text).post() }
    }
}

/// Genres: add, rename, retire and bring back the genres writers choose from.
struct AdminGenresView: View {
    let model: AppModel
    @State private var genres: AdminGenresModel

    init(model: AppModel) {
        self.model = model
        _genres = State(initialValue: AdminGenresModel(service: model.moderation))
    }

    private var state: GenresState { genres.state }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                Text("""
                    Genres writers choose for their novels. Add new ones, rename them, or retire those \
                    that should no longer be chosen.
                    """)
                    .font(.app(.subheadline))
                    .foregroundStyle(Color.Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                AddGenreCard(state: state, model: genres)
                if let done = state.done {
                    NoticeView(tone: .success, message: done.text)
                        .accessibilityIdentifier("admin.genres.done")
                }
                content
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
        }
        .background(Color.Theme.background)
        .navigationTitle(Text("Genres"))
        .scrollDismissesKeyboard(.interactively)
        .refreshable { await genres.load() }
        .task {
            await genres.load()
            #if DEBUG
            genres.applyFixture()
            #endif
        }
        .alert(
            Text(verbatim: String(localized: "Retire \(state.confirmingRetire?.name ?? "")?", locale: .app)),
            isPresented: retireShown,
            presenting: state.confirmingRetire
        ) { _ in
            Button("Retire genre", role: .destructive) { genres.confirmRetire() }
                .accessibilityIdentifier("admin.genre.retire.confirm")
            Button("Cancel", role: .cancel) { genres.dismissRetire() }
        } message: { genre in
            Text(verbatim: String(localized: """
                \(genre.novelCount) novels use this genre. Existing novels keep it and readers can still \
                filter by it, but writers can no longer choose it for a novel. You can bring it back later.
                """, locale: .app))
        }
    }

    @ViewBuilder private var content: some View {
        switch state.phase {
        case .loading:
            LoadingStateView(label: String(localized: "Loading genres…"))
        case .error(let error):
            ErrorStateView(title: String(localized: "Could not load genres"), error: error) {
                Task { await genres.load() }
            }
            .accessibilityIdentifier("admin.genres.error")
        case .empty:
            EmptyStateView(
                systemImage: "tag",
                title: String(localized: "No genres yet"),
                message: String(localized: """
                    Writers pick from this list when they describe a novel. Add the first genre with the form above.
                    """)
            )
            .accessibilityIdentifier("admin.genres.empty")
        case .ready:
            if let error = state.refreshError {
                NoticeView(tone: .warning, title: String(localized: "Could not refresh the genres"),
                           message: error.adminMessage)
            }
            ForEach(state.items) { genre in
                GenreRow(genre: genre, state: state, model: genres)
            }
        }
    }

    private var retireShown: Binding<Bool> {
        Binding {
            genres.state.confirmingRetire != nil
        } set: { shown in
            if !shown { genres.dismissRetire() }
        }
    }
}
