import AlbedoKit
import Observation
import SwiftUI

/// The library screen's state; the rules live in `LibraryState`.
@MainActor
@Observable
final class LibraryModel {
    private(set) var state = LibraryState()
    /// The novel whose first chapter is being looked up for "Start reading".
    private(set) var openingId: String?

    private let service: NovelsService?
    /// The screen is on top of its tab; opening a chapter after a lookup only
    /// happens while it is.
    private var isVisible = false

    init(service: NovelsService?) {
        self.service = service
    }

    /// The screen appeared (first time, back from a novel page or the reader,
    /// or another tab): load again so changes made elsewhere show.
    func appear() async {
        isVisible = true
        await load()
    }

    /// The screen went away: the Undo offer ends with it.
    func leave() {
        isVisible = false
        state.leave()
    }

    /// Loads the library; rows on screen stay until the answer arrives. An
    /// answer that may predate a confirmed removal or Undo is loaded again.
    func load() async {
        guard let service else { return }
        var request = state.load()
        for _ in 0..<3 {
            do {
                let items = try await service.library()
                guard state.receive(items, for: request) else { return }
            } catch {
                // Leaving the screen or a newer refresh cancelled it: not a network error.
                if Task.isCancelled {
                    state.cancel(request)
                } else {
                    state.fail(error, for: request)
                }
                return
            }
            guard !Task.isCancelled else {
                state.cancel(request)
                return
            }
            request = state.load()
        }
        // Writes kept landing between loads; show what the service says now on the next visit.
        state.cancel(request)
    }

    /// Takes the novel off the list at once and removes it on the service.
    /// The request is not tied to the screen, so leaving does not cancel it;
    /// when it fails the row comes back with a message.
    func remove(_ novelId: String) {
        guard let service, state.remove(novelId) != nil else { return }
        Task {
            do throws(APIError) {
                try await service.setInLibrary(false, novelId: novelId)
                state.removeSucceeded(novelId)
            } catch {
                state.removeFailed(novelId, error: error)
            }
        }
    }

    /// Adds the removed novel back.
    func undo() {
        guard let service, let item = state.startUndo() else { return }
        Task {
            do throws(APIError) {
                try await service.setInLibrary(true, novelId: item.id)
                state.undoSucceeded(item.id)
            } catch {
                state.undoFailed(item.id, error: error)
            }
        }
    }

    /// "Start reading": the first published chapter, else the novel page.
    func startReading(_ item: LibraryNovel, push: @escaping @MainActor (NovelsRoute) -> Void) {
        guard let service, openingId == nil else { return }
        openingId = item.id
        state.dismissActionError()
        Task {
            defer { openingId = nil }
            let route: NovelsRoute
            do throws(APIError) {
                if let chapterId = try await service.firstChapterId(of: item) {
                    route = .chapter(novelId: item.id, chapterId: chapterId)
                } else {
                    route = .novel(id: item.id)
                }
            } catch {
                guard error.statusCode == 404 else {
                    if isVisible { state.openFailed(item, error: error) }
                    return
                }
                // Gone since the list loaded: the novel page says so.
                route = .novel(id: item.id)
            }
            if isVisible { push(route) }
        }
    }

    func dismissActionError() {
        state.dismissActionError()
    }
}

/// Library: the novels the reader saved, where they are in each and what is new.
struct LibraryView: View {
    let model: AppModel
    @State private var library: LibraryModel

    init(model: AppModel) {
        self.model = model
        _library = State(initialValue: LibraryModel(service: model.novels))
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                notices
                content
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
        }
        .task { await library.appear() }
        .onDisappear { library.leave() }
        .refreshable { await library.load() }
        .novelsDestinations(model: model, stack: .library)
    }

    // MARK: Notices

    @ViewBuilder private var notices: some View {
        if let removal = library.state.undo {
            UndoBanner(
                title: removal.item.novel.title,
                isUndoing: library.state.isUndoing,
                undo: library.undo
            )
        }
        if let failure = library.state.actionError {
            NoticeView(tone: .error, title: failure.title, message: failure.message)
                .accessibilityIdentifier("library.actionError")
        }
        if library.state.phase == .ready, let error = library.state.refreshError {
            NoticeView(
                tone: .warning,
                title: String(localized: "Could not refresh your library"),
                message: error.message
            )
            .accessibilityIdentifier("library.refreshError")
        }
    }

    // MARK: Content

    @ViewBuilder private var content: some View {
        switch library.state.phase {
        case .loading:
            LoadingStateView(label: String(localized: "Loading your library…"))
                .accessibilityIdentifier("library.loading")
        case .error(let error):
            ErrorStateView(title: String(localized: "Unable to load your library"), error: error) {
                Task { await library.load() }
            }
            .accessibilityIdentifier("library.error")
        case .empty:
            EmptyStateView(
                systemImage: "books.vertical",
                title: String(localized: "Your library is empty"),
                message: String(localized: "Open a novel and choose “Add to library” to keep it here.")
            ) {
                Button("Browse novels") { model.browseNovels(from: .library) }
                    .buttonStyle(PrimaryButtonStyle())
                    .fixedSize()
                    .accessibilityIdentifier("library.browse")
            }
            .accessibilityIdentifier("library.empty")
        case .ready:
            ForEach(library.state.items) { item in
                LibraryRowView(
                    item: item,
                    novelsBaseURL: model.configuration?.novelsBaseURL,
                    canRemove: library.state.canRemove,
                    isOpening: library.openingId == item.id,
                    read: { read(item) },
                    remove: { library.remove(item.id) }
                )
            }
        }
    }

    private func read(_ item: LibraryNovel) {
        if let chapterId = item.reading.continueChapterId {
            // The reader restores the server-saved position in this chapter.
            // A second tap before the push lands opens it once.
            let route = NovelsRoute.chapter(novelId: item.id, chapterId: chapterId)
            guard model.libraryPath.last != route else { return }
            model.libraryPath.append(route)
        } else {
            library.startReading(item) { route in
                if model.libraryPath.last != route { model.libraryPath.append(route) }
            }
        }
    }
}

extension LibraryState.ActionFailure {
    var title: String {
        switch self {
        case .remove(let title, _): String(localized: "Could not remove “\(title)” from your library", locale: .app)
        case .undo(let title, _): String(localized: "Could not add “\(title)” back to your library", locale: .app)
        case .open(let title, _): String(localized: "Could not open “\(title)”", locale: .app)
        }
    }

    var message: String {
        switch self {
        case .remove(_, let error), .undo(_, let error), .open(_, let error): error.message
        }
    }
}

/// "Removed … from your library" with Undo.
private struct UndoBanner: View {
    let title: String
    let isUndoing: Bool
    let undo: () -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                message
                Spacer(minLength: 0)
                button
            }
            VStack(alignment: .leading, spacing: 8) {
                message
                button
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.Theme.link.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.Theme.link.opacity(0.5), lineWidth: 1))
        .accessibilityIdentifier("library.removed")
    }

    private var message: some View {
        Text(verbatim: String(localized: "Removed “\(title)” from your library.", locale: .app))
            .font(.app(.subheadline))
            .foregroundStyle(Color.Theme.textPrimary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var button: some View {
        Button(action: undo) {
            HStack(spacing: 6) {
                if isUndoing { ProgressView().controlSize(.small) }
                Text("Undo")
            }
            .font(.app(.subheadline, weight: .semibold))
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .foregroundStyle(Color.Theme.textPrimary)
            .background(Color.Theme.surface, in: Capsule())
            .overlay(Capsule().stroke(Color.Theme.border, lineWidth: 1))
        }
        .disabled(isUndoing)
        .accessibilityIdentifier("library.undo")
    }
}
