import AlbedoKit
import Observation
import SwiftUI

/// One moderated novel's state; the rules live in `ModeratedNovelState`.
/// Actions are not tied to the screen, so leaving never cancels one.
@MainActor
@Observable
final class AdminNovelModel {
    private(set) var state: ModeratedNovelState
    private let service: ModerationService?
    /// The novel as the service now has it, for the Novels list.
    private let changed: @MainActor (ModeratedNovel) -> Void

    init(
        novelId: String,
        service: ModerationService?,
        changed: @escaping @MainActor (ModeratedNovel) -> Void = { _ in }
    ) {
        state = ModeratedNovelState(novelId: novelId)
        self.service = service
        self.changed = changed
    }

    /// Loads the novel; an answer that may predate a confirmed action is loaded again.
    func load() async {
        guard let service else { return }
        for _ in 0..<3 {
            let request = state.load()
            do throws(ModerationRequestError) {
                let novel = try await service.novel(state.novelId)
                guard !Task.isCancelled else { return state.cancel(request) }
                switch state.receive(novel, for: request) {
                case .shown:
                    changed(novel)
                    return
                case .dropped:
                    return
                case .loadAgain:
                    continue
                }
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

    func openTakedown() { state.openTakedown() }
    func openRestore() { state.openRestore() }
    func editReason(_ text: String) { state.editReason(text) }
    func dismissDialog() { state.dismissDialog() }
    func doneShown() { state.doneShown() }

    func confirm() {
        guard let service, let action = state.confirm() else { return }
        let novelId = state.novelId
        Task {
            do throws(ModerationRequestError) {
                let answer: ModeratedNovel
                switch action {
                case .takedown(let reason): answer = try await service.takedown(novelId: novelId, reason: reason)
                case .restore: answer = try await service.restore(novelId: novelId)
                }
                state.succeeded(action, answer: answer)
                changed(answer)
                if let done = state.done { AccessibilityNotification.Announcement(done.text).post() }
            } catch {
                if error.error == .signedOut {
                    state.cancelled(action)
                } else if state.failed(action, error: error.error, field: error.field) {
                    await load()
                }
            }
        }
    }
}

/// A published novel for administrators: moderation state and history,
/// Take down / Change reason / Restore, details and published chapters.
struct AdminNovelView: View {
    let model: AppModel
    @State private var page: AdminNovelModel

    init(model: AppModel, novelId: String) {
        self.model = model
        _page = State(initialValue: AdminNovelModel(novelId: novelId, service: model.moderation) { [weak model] novel in
            model?.moderatedNovelChanged(novel)
        })
    }

    private var state: ModeratedNovelState { page.state }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                switch state.phase {
                case .loading:
                    LoadingStateView(label: String(localized: "Loading novel…"))
                case .error(.notFound):
                    EmptyStateView(
                        systemImage: "book.closed",
                        title: String(localized: "Novel not found"),
                        message: String(localized: """
                            No published novel has this ID. Novels that were never published do not appear \
                            in administration.
                            """)
                    )
                    .accessibilityIdentifier("admin.novel.notFound")
                case .error(let error):
                    ErrorStateView(title: String(localized: "Could not load this novel"), error: error) {
                        Task { await page.load() }
                    }
                case .ready:
                    if let novel = state.novel { content(novel) }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
        }
        .background(Color.Theme.background)
        .navigationTitle(Text("Novel"))
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await page.load() }
        .task {
            await page.load()
            #if DEBUG
            page.applyFixture()
            #endif
        }
        .sheet(isPresented: dialogShown) {
            if let novel = state.novel, let dialog = state.dialog {
                ModerationActionSheet(title: novel.novel.title, dialog: dialog, state: state, model: page)
            }
        }
    }

    @ViewBuilder
    private func content(_ novel: ModeratedNovel) -> some View {
        if let error = state.refreshError {
            NoticeView(tone: .warning, title: String(localized: "Could not refresh this novel"),
                       message: error.adminMessage)
        }
        if let done = state.done {
            NoticeView(tone: .success, message: done.text)
                .accessibilityIdentifier("admin.novel.done")
        }
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: novel.novel.title)
                .font(.app(.title2, weight: .semibold))
                .foregroundStyle(Color.Theme.textPrimary)
                .accessibilityAddTraits(.isHeader)
            if let author = novel.author {
                Text(verbatim: String(localized: "by \(author)", locale: .app))
                    .font(.app(.subheadline))
                    .foregroundStyle(Color.Theme.textSecondary)
            }
        }
        .accessibilityElement(children: .combine)
        moderationCard(novel)
        ModeratedNovelDetails(novel: novel)
        ModeratedChapterList(novel: novel)
    }

    private func moderationCard(_ novel: ModeratedNovel) -> some View {
        Card {
            HStack {
                Text("Moderation")
                    .font(.app(.headline))
                    .foregroundStyle(Color.Theme.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                BadgeView(text: novel.moderation.state.label, color: novel.moderation.state.color)
            }
            Text(verbatim: novel.moderation.summary)
                .font(.app(.subheadline))
                .foregroundStyle(Color.Theme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            if novel.isTakenDown, let reason = novel.moderation.reason.map(AdminRules.trimmed), !reason.isEmpty {
                AdminDetailRow(label: String(localized: "Reason shown to the author"), value: reason)
            }
            Text(verbatim: novel.isTakenDown
                ? String(localized: """
                    Readers cannot open this novel or its chapters, and it is left out of the catalog and \
                    libraries. The author can still edit it but cannot publish until it is restored.
                    """)
                : String(localized: """
                    Taking the novel down hides it from readers at once. Favorites, reading progress, and \
                    chapters are kept, so restoring it brings everything back.
                    """))
                .font(.app(.footnote))
                .foregroundStyle(Color.Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            actions(novel)
        }
    }

    private func actions(_ novel: ModeratedNovel) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { actionButtons(novel) }
            VStack(alignment: .leading, spacing: 8) { actionButtons(novel) }
        }
        .disabled(state.isActing)
    }

    @ViewBuilder
    private func actionButtons(_ novel: ModeratedNovel) -> some View {
        let title = novel.novel.title
        if novel.isTakenDown {
            Button { page.openRestore() } label: {
                Label("Restore", systemImage: "arrow.uturn.backward")
            }
            .buttonStyle(.borderedProminent)
            .tint(Color.Theme.success)
            .accessibilityLabel(Text(verbatim: String(localized: "Restore \(title)", locale: .app)))
            .accessibilityIdentifier("admin.novel.restore")
            Button { page.openTakedown() } label: {
                Label("Change reason", systemImage: "square.and.pencil")
            }
            .buttonStyle(.bordered)
            .accessibilityLabel(Text(verbatim: String(localized: "Change the takedown reason of \(title)",
                locale: .app)))
            .accessibilityIdentifier("admin.novel.changeReason")
        } else {
            Button(role: .destructive) { page.openTakedown() } label: {
                Label("Take down", systemImage: "eye.slash")
            }
            .buttonStyle(.borderedProminent)
            .tint(Color.Theme.error)
            .accessibilityLabel(Text(verbatim: String(localized: "Take down \(title)", locale: .app)))
            .accessibilityIdentifier("admin.novel.takedown")
        }
    }

    private var dialogShown: Binding<Bool> {
        Binding {
            page.state.dialog != nil
        } set: { shown in
            if !shown { page.dismissDialog() }
        }
    }
}

/// IDs, ISBN, genres, tags, counts, the latest chapter and the synopsis.
private struct ModeratedNovelDetails: View {
    let novel: ModeratedNovel

    var body: some View {
        Card {
            Text("Details")
                .font(.app(.headline))
                .foregroundStyle(Color.Theme.textPrimary)
                .accessibilityAddTraits(.isHeader)
            AdminDetailRow(label: String(localized: "Novel ID"), value: novel.id)
            AdminDetailRow(label: String(localized: "Author ID"), value: novel.novel.authorId ?? "—")
            if let isbn = novel.isbn, !isbn.isEmpty {
                AdminDetailRow(label: String(localized: "ISBN"), value: isbn)
            }
            AdminDetailRow(label: String(localized: "Genres"),
                           value: novel.novel.genres.isEmpty ? "—" : novel.novel.genres.joined(separator: ", "))
            AdminDetailRow(label: String(localized: "Tags"),
                           value: novel.novel.tags.isEmpty ? "—" : novel.novel.tags.joined(separator: ", "))
            AdminDetailRow(
                label: String(localized: "Chapters and favorites"),
                value: ModerationFormat.counts(chapters: novel.novel.publishedChapterCount,
                                               favorites: novel.novel.favoriteCount)
            )
            AdminDetailRow(label: String(localized: "Latest chapter"),
                           value: AdminFormat.dateTime(novel.novel.latestChapterPublishedAt) ?? "—")
            if !novel.novel.synopsis.isEmpty {
                AdminDetailRow(label: String(localized: "Synopsis"), value: novel.novel.synopsis)
            }
        }
    }
}

/// The published chapters, each opening its text.
private struct ModeratedChapterList: View {
    let novel: ModeratedNovel

    static func readLabel(_ chapter: ModeratedChapter) -> String {
        String(localized: "Read chapter \(chapter.number), \(chapter.title)", locale: .app)
    }

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 4) {
                Text("Published chapters")
                    .font(.app(.headline))
                    .foregroundStyle(Color.Theme.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Text("Only published text is shown; drafts and unpublished edits stay private to the author.")
                    .font(.app(.footnote))
                    .foregroundStyle(Color.Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            let chapters = novel.chapters ?? []
            if chapters.isEmpty {
                NoticeView(
                    tone: .info,
                    title: String(localized: "No chapters are published right now"),
                    message: String(localized: """
                        The author has unpublished or deleted every chapter. Readers cannot open this novel \
                        until one is published again.
                        """)
                )
            }
            ForEach(chapters) { chapter in
                NavigationLink(value: AdminRoute.chapter(novelId: novel.id, chapterId: chapter.chapterId)) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: "\(chapter.number.formatted(.number.locale(.app))). \(chapter.title)")
                                .font(.app(.subheadline, weight: .medium))
                                .foregroundStyle(Color.Theme.textPrimary)
                                .multilineTextAlignment(.leading)
                            if let published = AdminFormat.dateTime(chapter.lastPublishedAt ?? chapter.publishedAt) {
                                Text(verbatim: String(localized: "Published \(published)", locale: .app))
                                    .font(.app(.caption))
                                    .foregroundStyle(Color.Theme.textSecondary)
                            }
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                            .font(.app(.footnote, weight: .semibold))
                            .foregroundStyle(Color.Theme.textSecondary)
                            .accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityLabel(Text(verbatim: Self.readLabel(chapter)))
                .accessibilityIdentifier("admin.chapter.\(chapter.chapterId)")
            }
        }
    }
}
