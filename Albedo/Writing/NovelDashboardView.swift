import AlbedoKit
import SwiftUI

/// A confirmed chapter action waiting for the writer's answer.
struct PendingChapterAction: Identifiable, Equatable {
    let action: ChapterAction
    let chapter: ManuscriptChapter
    var id: String { chapter.chapterId }
}

/// A novel's page for its author: the header, a takedown notice, and the
/// Chapters and Settings sections.
struct NovelDashboardView: View {
    let model: AppModel
    @State private var page: NovelDashboardModel
    @State private var genres: GenreChoices
    @State private var pending: PendingChapterAction?
    @State private var confirmsDelete = false

    init(model: AppModel, novelId: String) {
        self.model = model
        _page = State(initialValue: NovelDashboardModel(
            novelId: novelId, service: model.manuscripts, username: model.session?.username ?? ""
        ))
        _genres = State(initialValue: GenreChoices(service: model.novels))
    }

    private var state: NovelDashboardState { page.state }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                switch state.phase {
                case .loading:
                    LoadingStateView(label: String(localized: "Loading novel…"))
                        .accessibilityIdentifier("dashboard.loading")
                case .error(let error):
                    loadError(error)
                case .empty, .ready:
                    if let novel = state.novel {
                        loaded(novel)
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Color.Theme.background)
        .navigationTitle(Text(verbatim: state.novel?.title ?? ""))
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await page.load() }
        .task { await page.load() }
        .discardGuard(isDirty: page.form?.hasChanges == true) {
            if model.writerPath.last == .novel(id: page.novelId) { model.writerPath.removeLast() }
        }
        .alert(
            pending.map(confirmTitle) ?? "",
            isPresented: Binding { pending != nil } set: { if !$0 { pending = nil } },
            presenting: pending
        ) { pending in
            Button(confirmLabel(pending), role: pending.action == .publish || pending.action == .publishChanges
                   ? nil : .destructive) {
                page.run(pending.action, chapterId: pending.chapter.chapterId)
            }
            Button("Cancel", role: .cancel) {}
        } message: { pending in
            Text(verbatim: confirmMessage(pending))
        }
        .sheet(isPresented: $confirmsDelete) {
            if let novel = state.novel {
                DeleteNovelSheet(novel: novel, page: page) {
                    confirmsDelete = false
                    model.writerPath = []
                }
            }
        }
    }

    private func loadError(_ error: ContentError) -> some View {
        VStack(spacing: 12) {
            ErrorStateView(title: String(localized: "Unable to open this novel"), error: error) {
                Task { await page.load() }
            }
            Button("My novels") { model.writerPath = [] }
                .accessibilityIdentifier("dashboard.back")
        }
        .accessibilityIdentifier("dashboard.error")
    }

    @ViewBuilder
    private func loaded(_ novel: Manuscript) -> some View {
        NovelDashboardHeader(novel: novel, model: model, chapters: state.chapters, isCreating: state.isCreating,
                             canCreate: state.isIdle, newChapter: newChapter)
        if let moderation = novel.moderation, novel.isTakenDown {
            TakedownNoticeView(moderation: moderation)
        }
        if let error = state.refreshError {
            NoticeView(tone: .warning, title: String(localized: "Could not refresh this novel"),
                       message: error.writerMessage)
                .accessibilityIdentifier("dashboard.refreshError")
        }
        Picker(selection: Bindable(page).section) {
            Text("Chapters").tag(NovelDashboardModel.Section.chapters)
            Text("Settings").tag(NovelDashboardModel.Section.settings)
        } label: {
            Text("Novel sections")
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("dashboard.section")
        switch page.section {
        case .chapters:
            ChapterListSection(page: page, pending: $pending, newChapter: newChapter, open: open)
        case .settings:
            settings
        }
    }

    @ViewBuilder private var settings: some View {
        if page.form != nil {
            let form = Binding { page.form ?? NovelFormState() } set: { page.form = $0 }
            if page.form?.didSave == true {
                NoticeView(tone: .success,
                           message: String(localized: "Novel details saved. Readers see the changes at once."))
                    .accessibilityIdentifier("settings.saved")
            }
            NovelFormView(
                state: form,
                genres: genres,
                submitLabel: page.form?.isSaving == true
                    ? String(localized: "Saving…") : String(localized: "Save changes"),
                submit: page.saveSettings
            ) {
                if let novel = state.novel {
                    CoverUploadField(novel: novel, model: model, cover: page.cover, changed: page.coverChanged)
                }
            }
            if page.form?.hasChanges == true {
                Button("Discard changes") { page.form?.reset() }
                    .disabled(page.form?.isSaving == true)
                    .accessibilityIdentifier("settings.discard")
            }
            DangerZone { confirmsDelete = true }
        }
    }

    /// A new chapter opens in the editor.
    private func newChapter() {
        Task {
            guard let chapter = await page.newChapter() else { return }
            open(chapter.chapterId)
        }
    }

    private func open(_ chapterId: String) {
        let route = WriterRoute.chapter(novelId: page.novelId, chapterId: chapterId)
        // A second tap before the push lands opens the editor once.
        guard model.writerPath.last != route else { return }
        model.writerPath.append(route)
    }

    // MARK: Confirmation text

    private func confirmTitle(_ pending: PendingChapterAction) -> String {
        let title = pending.chapter.title
        return switch pending.action {
        case .publish: String(localized: "Publish “\(title)”?", locale: .app)
        case .publishChanges: String(localized: "Publish changes to “\(title)”?", locale: .app)
        case .unpublish: String(localized: "Unpublish “\(title)”?", locale: .app)
        case .delete: String(localized: "Delete “\(title)”?", locale: .app)
        }
    }

    private func confirmLabel(_ pending: PendingChapterAction) -> String {
        switch pending.action {
        case .publish: String(localized: "Publish")
        case .publishChanges: String(localized: "Publish changes")
        case .unpublish: String(localized: "Unpublish")
        case .delete: String(localized: "Delete chapter")
        }
    }

    private func confirmMessage(_ pending: PendingChapterAction) -> String {
        switch pending.action {
        case .publish:
            let number = state.readerNumber(of: pending.id)
            var parts = [String(localized: "Readers can open this chapter right away, as chapter \(number).",
                locale: .app)]
            if state.novel?.isPublished == false {
                parts.append(String(localized: "This also publishes the novel, so it appears in the catalog."))
            }
            parts.append(String(localized: """
                You can keep editing afterwards. \
                Readers see edits only after you publish the changes.
                """))
            return parts.joined(separator: " ")
        case .publishChanges:
            return String(localized: "Readers will see the latest saved text instead of the version they see now.")
        case .unpublish:
            return String(localized: """
                Readers can no longer open this chapter. Your text and its history are kept, \
                and you can publish it again later.
                """)
        case .delete:
            let base = String(localized: "This deletes the chapter and all its saved versions. It cannot be undone.")
            return pending.chapter.status == .published
                ? base + " " + String(localized: "Readers lose access to it immediately.")
                : base
        }
    }
}

/// Cover, state, title, counts and the main actions of a novel's page.
private struct NovelDashboardHeader: View {
    let novel: Manuscript
    let model: AppModel
    let chapters: [ManuscriptChapter]
    let isCreating: Bool
    let canCreate: Bool
    let newChapter: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 14) {
                if !dynamicTypeSize.isAccessibilitySize {
                    ManuscriptCoverView(novel: novel, model: model)
                        .frame(width: 88)
                }
                VStack(alignment: .leading, spacing: 6) {
                    WrappingBadges(novel: novel)
                    Text(verbatim: novel.title)
                        .font(.app(.title2, weight: .semibold))
                        .foregroundStyle(Color.Theme.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    let published = chapters.filter { $0.status == .published }.count
                    Text(verbatim: WriterFormat.counts(published: published, drafts: chapters.count - published))
                        .font(.app(.subheadline))
                        .foregroundStyle(Color.Theme.textSecondary)
                    if !novel.isPublished {
                        Text("Readers see this novel once you publish its first chapter.")
                            .font(.app(.footnote))
                            .foregroundStyle(Color.Theme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { buttons }
                VStack(alignment: .leading, spacing: 10) { buttons }
            }
        }
    }

    private var isReader: Bool {
        model.session.map { AppArea.novels.isAllowed(for: $0.roles) } ?? false
    }

    @ViewBuilder private var buttons: some View {
        Button(action: newChapter) {
            HStack(spacing: 6) {
                if isCreating { ProgressView() }
                Text("New chapter")
            }
        }
        .buttonStyle(PrimaryButtonStyle())
        .fixedSize()
        .disabled(!canCreate)
        .accessibilityIdentifier("dashboard.newChapter")
        if novel.isPublished, !novel.isTakenDown, isReader {
            Button("View as reader") { model.openAsReader(novelId: novel.id) }
                .fixedSize()
                .accessibilityIdentifier("dashboard.viewAsReader")
        }
    }
}

/// "Delete novel", apart from the other settings.
private struct DangerZone: View {
    let delete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Danger zone")
                .font(.app(.headline))
                .foregroundStyle(Color.Theme.error)
                .accessibilityAddTraits(.isHeader)
            Text("""
                Deleting the novel removes every chapter, all saved versions, and readers' library entries. \
                This cannot be undone.
                """)
                .font(.app(.subheadline))
                .foregroundStyle(Color.Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Delete novel", role: .destructive, action: delete)
                .accessibilityIdentifier("settings.delete")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .overlay(RoundedRectangle(cornerRadius: ThemeTokens.cornerRadius).stroke(Color.Theme.error.opacity(0.4)))
        .padding(.top, 12)
    }
}

/// Deleting a novel needs its title typed.
private struct DeleteNovelSheet: View {
    let novel: Manuscript
    let page: NovelDashboardModel
    let deleted: () -> Void

    @State private var typed = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(verbatim: String(localized: """
                        This permanently deletes “\(novel.title)”, all its chapters, and every saved version.
                        """, locale: .app))
                        .foregroundStyle(Color.Theme.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Type the novel’s title to confirm")
                            .font(.app(.subheadline, weight: .medium))
                            .foregroundStyle(Color.Theme.textSecondary)
                        TextField(text: $typed) { Text(verbatim: novel.title) }
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .boxed(error: false)
                            .accessibilityIdentifier("delete.confirm")
                    }
                    if let error = page.deleteError {
                        NoticeView(tone: .error, message: error.writerMessage)
                    }
                    Button(role: .destructive) {
                        Task {
                            if await page.deleteNovel() { deleted() }
                        }
                    } label: {
                        HStack(spacing: 8) {
                            if page.isDeleting { ProgressView() }
                            Text("Delete novel")
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Color.Theme.error)
                    .disabled(!NovelDeletion.isConfirmed(typed: typed, title: novel.title) || page.isDeleting)
                    .accessibilityIdentifier("delete.submit")
                }
                .padding(16)
            }
            .background(Color.Theme.background)
            .navigationTitle(Text("Delete this novel?"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.disabled(page.isDeleting)
                }
            }
            .onAppear { page.clearDeleteError() }
        }
        .interactiveDismissDisabled(page.isDeleting)
    }
}
