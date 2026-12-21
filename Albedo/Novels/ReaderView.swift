import AlbedoKit
import Observation
import SwiftUI

/// The reader's state: the open chapter, the table of contents and the
/// progress saver.
@MainActor
@Observable
final class ReaderModel {
    enum Phase: Equatable {
        case loading
        case notFound
        case failed(ContentError)
        case ready(ChapterContent)
    }

    enum ContentsState: Equatable {
        case idle
        case loading
        case failed(ContentError)
        case loaded([PublishedChapter])
    }

    let novelId: String
    private(set) var chapterId: String
    private(set) var phase = Phase.loading
    private(set) var contents = ContentsState.idle
    /// The scroll fraction to restore once the chapter is laid out.
    private(set) var pendingRestore: Double?
    /// Bumped on every chapter shown, so the view scrolls and restores once per chapter.
    private(set) var openCount = 0
    /// Scrolling counts as reading only once the chapter is shown at its
    /// starting place; layout and restoring never save.
    private(set) var tracksScrolling = false
    /// The open chapter's paragraphs, split once when it arrives.
    private(set) var paragraphs: [String] = []

    private let service: NovelsService?
    private let saver: ProgressSaver?
    /// Server progress, read until a chapter has been shown (see `ReaderProgressState`).
    private var progress = ReaderProgressState()
    /// How the chapter on screen opens; applied once it is shown at its place.
    private var plan: OpeningPlan?
    private var started = false

    init(novelId: String, chapterId: String, service: NovelsService?) {
        self.novelId = novelId
        self.chapterId = chapterId
        self.service = service
        saver = service.map { service in
            ProgressSaver { input in try await service.saveProgress(input) }
        }
    }

    /// Loads the first chapter once; coming back to the screen keeps the place.
    func start() async {
        guard !started else { return }
        started = true
        await load()
    }

    var content: ChapterContent? {
        if case .ready(let content) = phase { return content }
        return nil
    }

    func load() async {
        guard let service else { return }
        tracksScrolling = false
        plan = nil
        phase = .loading
        let chapterId = chapterId
        async let serverProgress: Void = readServerProgress(service)
        do {
            let content = try await service.chapter(novelId: novelId, chapterId: chapterId)
            await serverProgress
            guard chapterId == self.chapterId else { return }
            let plan = progress.plan(for: content.chapterId)
            // Nothing is saved yet: `restored(chapter:)` starts saving once the
            // chapter is on screen at this place, so a failed load or a retry
            // never sends position 0 over the saved place.
            self.plan = plan
            pendingRestore = plan.restore
            paragraphs = Reader.paragraphs(content.body)
            phase = .ready(content)
            openCount += 1
        } catch {
            await serverProgress
            guard chapterId == self.chapterId else { return }
            if Task.isCancelled {
                // The screen went away mid-request: load again when it comes back.
                started = false
                return
            }
            let failure = ContentError(error)
            phase = failure == .notFound ? .notFound : .failed(failure)
        }
    }

    private func readServerProgress(_ service: NovelsService) async {
        guard progress.needsServerProgress else { return }
        do {
            progress.received(try await service.progress(novelId: novelId))
        } catch {
            // Unknown: read again on the next load, and save nothing on open.
        }
    }

    /// Opens another chapter; the place in this one is saved first.
    func go(to chapterId: String) async {
        guard chapterId != self.chapterId || content == nil else { return }
        await saver?.flush()
        self.chapterId = chapterId
        await load()
    }

    /// The reader scrolled (only after the restored place is shown).
    func scrolled(to fraction: Double) {
        guard tracksScrolling, content != nil else { return }
        saver?.scrolled(to: fraction)
    }

    /// The chapter is shown at its starting place: follow the reader's scrolling from now on.
    func restored(chapter openedAt: Int) {
        guard openedAt == openCount, let content, let plan else { return }
        self.plan = nil
        pendingRestore = nil
        progress.chapterShown()
        saver?.open(novelId: novelId, chapterId: content.chapterId, position: plan.restore ?? 0, save: plan.save)
        tracksScrolling = true
    }

    func flush() async {
        await saver?.flush()
    }

    func loadContents() async {
        guard let service else { return }
        if case .loaded = contents { return }
        contents = .loading
        do {
            contents = .loaded(try await service.chapters(novelId: novelId))
        } catch {
            contents = .failed(ContentError(error))
        }
    }

    func retryContents() async {
        contents = .idle
        await loadContents()
    }
}

/// Reads one published chapter with previous/next, the table of contents
/// and reader settings. The place in the chapter is saved to the server.
struct ReaderView: View {
    let model: AppModel
    let stack: NovelsStack
    @State private var reader: ReaderModel
    @State private var sheet: Sheet?
    @State private var viewportHeight: Double = 0
    @AppStorage(ReaderSettings.storageKey) private var storedSettings = Data()
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.legibilityWeight) private var legibilityWeight

    enum Sheet: String, Identifiable {
        case contents, settings
        var id: String { rawValue }
    }

    init(model: AppModel, novelId: String, chapterId: String, stack: NovelsStack) {
        self.model = model
        self.stack = stack
        _reader = State(initialValue: ReaderModel(novelId: novelId, chapterId: chapterId, service: model.novels))
    }

    private var settings: ReaderSettings {
        ReaderSettings.load(from: storedSettings.isEmpty ? nil : storedSettings)
    }

    private var palette: ReaderPalette {
        ReaderPalette.of(settings.theme)
    }

    var body: some View {
        let palette = palette
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    Color.clear.frame(height: 0).id(ScrollAnchor.top)
                    page
                        .padding(.horizontal, 20)
                        .padding(.top, 24)
                        .padding(.bottom, 48)
                        .frame(maxWidth: 680)
                        .frame(maxWidth: .infinity)
                }
                .background(scrollTracker)
                .id(ScrollAnchor.content)
            }
            .coordinateSpace(name: ScrollAnchor.space)
            .background(
                GeometryReader { geometry in
                    Color.clear
                        .onAppear { viewportHeight = geometry.size.height }
                        .onChange(of: geometry.size.height) { _, height in viewportHeight = height }
                }
            )
            .onChange(of: reader.openCount) { _, _ in
                Task { await restore(with: proxy) }
            }
        }
        .background(Color(palette.background).ignoresSafeArea())
        .foregroundStyle(Color(palette.text))
        .navigationTitle(Text(verbatim: reader.content?.novelTitle ?? ""))
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Color(palette.background), for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbarColorScheme(palette.isDark ? .dark : .light, for: .navigationBar)
        // The whole screen is for the text while reading.
        .toolbar(.hidden, for: .tabBar)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    sheet = .contents
                } label: {
                    Label("Contents", systemImage: "list.bullet")
                }
                .accessibilityIdentifier("reader.contents")
                Button {
                    sheet = .settings
                } label: {
                    Label("Reader settings", systemImage: "textformat.size")
                }
                .accessibilityIdentifier("reader.settings")
            }
        }
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .contents:
                ContentsSheet(reader: reader, palette: palette) { chapterId in
                    self.sheet = nil
                    Task { await reader.go(to: chapterId) }
                }
            case .settings:
                ReaderSettingsSheet(settings: settingsBinding, palette: palette)
            }
        }
        .task { await reader.start() }
        .onDisappear { Task { await reader.flush() } }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                // Back in the foreground: send a place that failed to save earlier.
                Task { await reader.flush() }
            } else {
                flushInBackground()
            }
        }
    }

    // MARK: Page

    @ViewBuilder private var page: some View {
        switch reader.phase {
        case .loading:
            LoadingStateView(label: String(localized: "Loading chapter…"))
        case .notFound:
            EmptyStateView(
                systemImage: "doc.questionmark",
                title: String(localized: "Chapter not available"),
                message: String(localized: """
                    This chapter does not exist or is not published. \
                    It may have been unpublished by its author.
                    """)
            ) {
                Button("Open the novel") {
                    model.setPath([.novel(id: reader.novelId)], in: stack)
                }
                .buttonStyle(PrimaryButtonStyle())
                .fixedSize()
            }
            .accessibilityIdentifier("reader.notFound")
        case .failed(let error):
            ErrorStateView(title: String(localized: "Unable to load this chapter"), error: error) {
                Task { await reader.load() }
            }
        case .ready(let content):
            chapter(content)
        }
    }

    private func chapter(_ content: ChapterContent) -> some View {
        let navigation = ChapterNavigation(content)
        let paragraphs = reader.paragraphs
        let typography = ReaderTypography(
            settings: settings, dynamicTypeSize: dynamicTypeSize, legibilityWeight: legibilityWeight
        )
        return VStack(alignment: .leading, spacing: 0) {
            Text("Chapter \(navigation.number) of \(navigation.total)")
                .appFont(.footnote, weight: .semibold)
                .textCase(.uppercase)
                .foregroundStyle(Color(palette.muted))
                .accessibilityIdentifier("reader.position")
            Text(verbatim: content.title.isEmpty ? String(localized: "Untitled chapter") : content.title)
                .font(typography.title)
                .padding(.top, 6)
                .accessibilityAddTraits(.isHeader)
            ChapterNavigationBar(navigation: navigation, palette: palette) { target in
                Task { await reader.go(to: target) }
            }
            .padding(.vertical, 24)
            if paragraphs.isEmpty {
                Text("This chapter has no text.").foregroundStyle(Color(palette.muted))
            }
            ForEach(Array(paragraphs.enumerated()), id: \.offset) { _, paragraph in
                Text(verbatim: paragraph)
                    .font(typography.body)
                    .lineSpacing(typography.lineSpacing)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.bottom, typography.bodySize)
                    .textSelection(.enabled)
            }
            if navigation.isLatest {
                EndOfChaptersView(number: navigation.number, palette: palette)
                    .padding(.top, 24)
            }
            ChapterNavigationBar(navigation: navigation, palette: palette) { target in
                Task { await reader.go(to: target) }
            }
            .padding(.top, 32)
        }
    }

    // MARK: Scroll position

    /// Reports the scroll offset of the chapter inside the scroll view.
    private var scrollTracker: some View {
        GeometryReader { geometry in
            let frame = geometry.frame(in: .named(ScrollAnchor.space))
            Color.clear.onChange(of: frame.minY) { _, minY in
                reader.scrolled(to: Reader.scrollFraction(
                    offset: -minY,
                    contentHeight: frame.height,
                    viewportHeight: viewportHeight
                ))
            }
        }
    }

    /// Shows a newly opened chapter from the top, or at the saved place, then
    /// starts following the reader's own scrolling.
    private func restore(with proxy: ScrollViewProxy) async {
        let opened = reader.openCount
        proxy.scrollTo(ScrollAnchor.top, anchor: .top)
        if let fraction = reader.pendingRestore, fraction > 0 {
            // Let the chapter lay out before scrolling into it.
            try? await Task.sleep(nanoseconds: 150_000_000)
            // Aligns the point `fraction` down the content with the same point
            // of the viewport: an offset of `fraction` of the scroll range.
            proxy.scrollTo(ScrollAnchor.content, anchor: UnitPoint(x: 0.5, y: fraction))
        }
        // Let the scroll settle before following it.
        try? await Task.sleep(nanoseconds: 300_000_000)
        reader.restored(chapter: opened)
    }

    /// Saves the place when the app leaves the foreground, with time granted
    /// to finish the request.
    private func flushInBackground() {
        let task = BackgroundTask()
        task.begin()
        Task {
            await reader.flush()
            task.end()
        }
    }

    private var settingsBinding: Binding<ReaderSettings> {
        Binding {
            settings
        } set: { value in
            storedSettings = value.encoded()
        }
    }
}

private enum ScrollAnchor {
    static let top = "reader.top"
    static let content = "reader.content"
    static let space = "reader.scroll"
}
