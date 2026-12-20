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

    private let service: NovelsService?
    private let saver: ProgressSaver?
    /// Server progress is read for the first chapter only; after that the
    /// reader itself has saved the newest place.
    private var checkedServerProgress = false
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
        phase = .loading
        let chapterId = chapterId
        async let saved = savedProgress(service)
        do {
            let content = try await service.chapter(novelId: novelId, chapterId: chapterId)
            let plan = Reader.openingPlan(saved: await saved, chapterId: content.chapterId)
            guard chapterId == self.chapterId else { return }
            saver?.open(
                novelId: novelId,
                chapterId: content.chapterId,
                position: plan.restore ?? 0,
                save: plan.save
            )
            pendingRestore = plan.restore
            phase = .ready(content)
            openCount += 1
        } catch {
            _ = await saved
            guard chapterId == self.chapterId else { return }
            let failure = ContentError(error)
            phase = failure == .notFound ? .notFound : .failed(failure)
        }
    }

    private func savedProgress(_ service: NovelsService) async -> SavedProgress {
        if checkedServerProgress { return .known(nil) }
        do {
            let progress = try await service.progress(novelId: novelId)
            checkedServerProgress = true
            return .known(progress)
        } catch {
            return .unknown
        }
    }

    /// Opens another chapter; the place in this one is saved first.
    func go(to chapterId: String) async {
        guard chapterId != self.chapterId || content == nil else { return }
        await saver?.flush()
        self.chapterId = chapterId
        // Moving between chapters always saves the new one at the top.
        checkedServerProgress = true
        await load()
    }

    /// The reader scrolled (only after the restored place is shown).
    func scrolled(to fraction: Double) {
        guard tracksScrolling, content != nil else { return }
        saver?.scrolled(to: fraction)
    }

    /// The chapter is shown at its starting place: follow the reader's scrolling from now on.
    func restored(chapter openedAt: Int) {
        guard openedAt == openCount else { return }
        pendingRestore = nil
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
    @State private var reader: ReaderModel
    @State private var sheet: Sheet?
    @State private var viewportHeight: Double = 0
    @AppStorage(ReaderSettings.storageKey) private var storedSettings = Data()
    @Environment(\.scenePhase) private var scenePhase

    enum Sheet: String, Identifiable {
        case contents, settings
        var id: String { rawValue }
    }

    init(model: AppModel, novelId: String, chapterId: String) {
        self.model = model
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
            if phase != .active { flushInBackground() }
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
                    model.novelsPath = [.novel(id: reader.novelId)]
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
        let paragraphs = Reader.paragraphs(content.body)
        let settings = settings
        return VStack(alignment: .leading, spacing: 0) {
            Text("Chapter \(navigation.number) of \(navigation.total)")
                .font(.footnote.weight(.semibold))
                .textCase(.uppercase)
                .foregroundStyle(Color(palette.muted))
                .accessibilityIdentifier("reader.position")
            Text(verbatim: content.title.isEmpty ? String(localized: "Untitled chapter") : content.title)
                .font(.system(
                    size: Double(settings.fontSize) * 1.4,
                    weight: .semibold,
                    design: settings.fontFamily.design
                ))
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
                    .font(.system(size: Double(settings.fontSize), design: settings.fontFamily.design))
                    .lineSpacing(Double(settings.fontSize) * (settings.lineSpacing.lineHeight - 1))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.bottom, Double(settings.fontSize))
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

/// Asks iOS for time to finish a save after the app leaves the foreground.
@MainActor
private final class BackgroundTask {
    private var identifier = UIBackgroundTaskIdentifier.invalid

    func begin() {
        identifier = UIApplication.shared.beginBackgroundTask { [weak self] in
            self?.end()
        }
    }

    func end() {
        guard identifier != .invalid else { return }
        UIApplication.shared.endBackgroundTask(identifier)
        identifier = .invalid
    }
}

private enum ScrollAnchor {
    static let top = "reader.top"
    static let content = "reader.content"
    static let space = "reader.scroll"
}

extension ReaderSettings.FontFamily {
    var design: Font.Design {
        self == .serif ? .serif : .default
    }
}
