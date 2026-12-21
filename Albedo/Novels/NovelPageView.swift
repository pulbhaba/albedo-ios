import AlbedoKit
import Observation
import SwiftUI

/// A novel page's state: the novel, its table of contents and the library toggle.
@MainActor
@Observable
final class NovelPageModel {
    enum Phase: Equatable {
        case loading
        case notFound
        case failed(ContentError)
        case ready(Novel)
    }

    enum ChaptersState: Equatable {
        case loading
        case failed(ContentError)
        case loaded([PublishedChapter])
    }

    let novelId: String
    private(set) var phase = Phase.loading
    private(set) var chapters = ChaptersState.loading
    private(set) var isUpdatingLibrary = false
    private(set) var libraryError: ContentError?
    /// A refresh failed while the novel is shown; the page stays as it was.
    private(set) var refreshError: ContentError?

    private let service: NovelsService?

    init(novelId: String, service: NovelsService?) {
        self.novelId = novelId
        self.service = service
    }

    var novel: Novel? {
        if case .ready(let novel) = phase { return novel }
        return nil
    }

    /// The Start or Continue reading target once the chapters are known.
    var target: ReadingTarget? {
        guard let novel, case .loaded(let list) = chapters else { return nil }
        return Reader.readingTarget(chapters: list, progress: novel.progress)
    }

    /// Loads the novel and its chapters. Content already shown stays while it
    /// refreshes (for example after returning from the reader).
    func load() async {
        guard let service else { return }
        if novel == nil { phase = .loading }
        async let chapterList = loadChapters(service)
        do {
            phase = .ready(try await service.novel(novelId))
            refreshError = nil
        } catch {
            let failure = ContentError(error)
            if Task.isCancelled {
                // The page went away mid-request; the next visit loads again.
            } else if failure == .notFound {
                phase = .notFound
            } else if novel != nil {
                refreshError = failure
            } else {
                phase = .failed(failure)
            }
        }
        await chapterList
    }

    func reloadChapters() async {
        guard let service else { return }
        chapters = .loading
        await loadChapters(service)
    }

    private func loadChapters(_ service: NovelsService) async {
        do {
            chapters = .loaded(try await service.chapters(novelId: novelId))
        } catch {
            if Task.isCancelled { return }
            if case .loaded = chapters { return }
            chapters = .failed(ContentError(error))
        }
    }

    /// Adds the novel to the library or removes it, then reloads the novel
    /// for the new library count. When only that reload fails, the change
    /// still shows (with the count adjusted here), since the service took it.
    func toggleLibrary() async {
        guard let service, let novel, !isUpdatingLibrary else { return }
        isUpdatingLibrary = true
        libraryError = nil
        defer { isUpdatingLibrary = false }
        let inLibrary = !novel.inLibrary
        do {
            try await service.setInLibrary(inLibrary, novelId: novelId)
        } catch {
            libraryError = ContentError(error)
            return
        }
        phase = .ready(novel.updatingLibrary(inLibrary))
        if let fresh = try? await service.novel(novelId) {
            phase = .ready(fresh)
        }
    }
}

/// A novel: cover, metadata, synopsis, Start/Continue reading, the library
/// toggle and the table of contents.
struct NovelPageView: View {
    let model: AppModel
    let stack: NovelsStack
    @State private var page: NovelPageModel

    init(model: AppModel, novelId: String, stack: NovelsStack) {
        self.model = model
        self.stack = stack
        _page = State(initialValue: NovelPageModel(novelId: novelId, service: model.novels))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                switch page.phase {
                case .loading:
                    LoadingStateView(label: String(localized: "Loading novel…"))
                case .notFound:
                    EmptyStateView(
                        systemImage: "book.closed",
                        title: String(localized: "Novel not found"),
                        message: String(localized: """
                            This novel does not exist or is not published yet. \
                            It may have been unpublished by its author.
                            """)
                    ) {
                        Button("Browse novels") { model.browseNovels(from: stack) }
                            .buttonStyle(PrimaryButtonStyle())
                            .fixedSize()
                    }
                    .accessibilityIdentifier("novel.notFound")
                case .failed(let error):
                    ErrorStateView(title: String(localized: "Unable to open this novel"), error: error) {
                        Task { await page.load() }
                    }
                case .ready(let novel):
                    if let error = page.refreshError {
                        NoticeView(
                            tone: .warning,
                            title: String(localized: "Could not refresh this novel"),
                            message: error.message
                        )
                    }
                    header(novel)
                    actions(novel)
                    details(novel)
                    contents(novel)
                }
            }
            .padding(16)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
        }
        .background(Color.Theme.background)
        .navigationTitle(Text(verbatim: page.novel?.title ?? ""))
        .navigationBarTitleDisplayMode(.inline)
        .task { await page.load() }
        .refreshable { await page.load() }
    }

    // MARK: Sections

    private func header(_ novel: Novel) -> some View {
        HStack(alignment: .top, spacing: 16) {
            CoverView(novel: novel, novelsBaseURL: model.configuration?.novelsBaseURL)
                .frame(width: 120)
            VStack(alignment: .leading, spacing: 8) {
                Text(verbatim: novel.title)
                    .font(.app(.title2, weight: .bold))
                    .foregroundStyle(Color.Theme.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                if let author = novel.authorLabel {
                    Text(verbatim: author)
                        .font(.app(.subheadline))
                        .foregroundStyle(Color.Theme.textSecondary)
                }
                if let status = novel.completionStatus {
                    BadgeView(text: status.label, color: status.color)
                }
                Text(verbatim: NovelFormat.chapters(novel.publishedChapterCount))
                    .font(.app(.footnote))
                    .foregroundStyle(Color.Theme.textSecondary)
                Text(verbatim: NovelFormat.libraries(novel.favoriteCount))
                    .font(.app(.footnote))
                    .foregroundStyle(Color.Theme.textSecondary)
                    .accessibilityIdentifier("novel.libraryCount")
            }
        }
    }

    @ViewBuilder private func actions(_ novel: Novel) -> some View {
        VStack(spacing: 10) {
            if let target = page.target {
                NavigationLink(value: NovelsRoute.chapter(novelId: novel.id, chapterId: target.chapter.chapterId)) {
                    Text(verbatim: target.resume
                         ? String(localized: "Continue reading · Chapter \(target.chapter.number)", locale: .app)
                         : String(localized: "Start reading"))
                }
                .buttonStyle(PrimaryButtonStyle())
                .accessibilityIdentifier("novel.read")
            }
            Button {
                Task { await page.toggleLibrary() }
            } label: {
                Label(
                    novel.inLibrary ? String(localized: "In library") : String(localized: "Add to library"),
                    systemImage: novel.inLibrary ? "bookmark.fill" : "bookmark"
                )
                .font(.app(.headline))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .foregroundStyle(novel.inLibrary ? Color.Theme.success : Color.Theme.textPrimary)
                .background(Color.Theme.surface, in: RoundedRectangle(cornerRadius: ThemeTokens.cornerRadius))
                .overlay(
                    RoundedRectangle(cornerRadius: ThemeTokens.cornerRadius)
                        .stroke(novel.inLibrary ? Color.Theme.success.opacity(0.6) : Color.Theme.border, lineWidth: 1)
                )
            }
            .disabled(page.isUpdatingLibrary)
            .accessibilityIdentifier("novel.library")
            if let error = page.libraryError {
                NoticeView(
                    tone: .error,
                    title: String(localized: "Could not update your library"),
                    message: error.message
                )
            }
        }
    }

    @ViewBuilder private func details(_ novel: Novel) -> some View {
        let synopsis = novel.synopsis.trimmingCharacters(in: .whitespacesAndNewlines)
        if !synopsis.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Synopsis").font(.app(.headline)).foregroundStyle(Color.Theme.textPrimary)
                // Plain text with its line breaks; never rendered as markup.
                Text(verbatim: synopsis)
                    .font(.app(.body))
                    .foregroundStyle(Color.Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        if !novel.genres.isEmpty || !novel.tags.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                if !novel.genres.isEmpty {
                    Text("Genres").font(.app(.subheadline, weight: .semibold)).foregroundStyle(Color.Theme.textPrimary)
                    chips(novel.genres.map { Genre.name(for: $0, in: []) })
                }
                if !novel.tags.isEmpty {
                    Text("Tags").font(.app(.subheadline, weight: .semibold)).foregroundStyle(Color.Theme.textPrimary)
                    chips(novel.tags.map { "#\($0)" })
                }
            }
        }
    }

    private func chips(_ values: [String]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(values, id: \.self) { value in
                    Text(verbatim: value)
                        .font(.app(.caption))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .foregroundStyle(Color.Theme.textSecondary)
                        .background(Color.Theme.raisedSurface, in: Capsule())
                }
            }
        }
    }

    @ViewBuilder private func contents(_ novel: Novel) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Table of contents").font(.app(.headline)).foregroundStyle(Color.Theme.textPrimary)
            switch page.chapters {
            case .loading:
                ProgressView().frame(maxWidth: .infinity).padding(.vertical, 16)
            case .failed(let error):
                NoticeView(tone: .error, title: String(localized: "The table of contents could not be loaded."),
                           message: error.message)
                if error.isRetryable {
                    Button("Try again") { Task { await page.reloadChapters() } }
                        .foregroundStyle(Color.Theme.link)
                }
            case .loaded(let chapters) where chapters.isEmpty:
                EmptyStateView(
                    systemImage: "doc.text",
                    title: String(localized: "No chapters published yet"),
                    message: novel.inLibrary
                        ? String(localized: """
                            This novel is in your library, so you can find it again when chapters arrive.
                            """)
                        : String(localized: "Add the novel to your library to find it again when chapters arrive.")
                )
            case .loaded(let chapters):
                LazyVStack(spacing: 0) {
                    ForEach(chapters) { chapter in
                        NavigationLink(value: NovelsRoute.chapter(novelId: novel.id, chapterId: chapter.chapterId)) {
                            ChapterRow(chapter: chapter, isCurrent: chapter.chapterId == novel.progress?.chapterId)
                        }
                        .buttonStyle(.plain)
                        if chapter.id != chapters.last?.id {
                            Divider().overlay(Color.Theme.border)
                        }
                    }
                }
                .background(Color.Theme.surface, in: RoundedRectangle(cornerRadius: ThemeTokens.cornerRadius))
            }
        }
    }
}

/// A table-of-contents row: number and title, marked when it is the reader's place.
struct ChapterRow: View {
    let chapter: PublishedChapter
    let isCurrent: Bool
    var textColor = Color.Theme.textPrimary
    var mutedColor = Color.Theme.textSecondary

    var body: some View {
        HStack(spacing: 12) {
            Text(verbatim: "\(chapter.number)")
                .font(.app(.subheadline).monospacedDigit())
                .foregroundStyle(mutedColor)
                .frame(minWidth: 28, alignment: .trailing)
            Text(verbatim: chapter.title.isEmpty ? String(localized: "Untitled chapter") : chapter.title)
                .font(.app(.body))
                .foregroundStyle(textColor)
                .multilineTextAlignment(.leading)
            Spacer(minLength: 8)
            if isCurrent {
                Image(systemName: "bookmark.fill")
                    .foregroundStyle(Color.Theme.link)
                    .accessibilityLabel(Text("Your place"))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 12)
        .contentShape(Rectangle())
    }
}
