import AlbedoKit
import Observation
import SwiftUI

/// A published chapter's state for administrators; the rules live in `ModeratedChapterState`.
@MainActor
@Observable
final class AdminChapterModel {
    private(set) var state: ModeratedChapterState
    let novelId: String
    private let service: ModerationService?

    init(novelId: String, chapterId: String, service: ModerationService?) {
        self.novelId = novelId
        state = ModeratedChapterState(chapterId: chapterId)
        self.service = service
    }

    /// Opens `chapterId` (the current chapter when `nil`).
    func open(_ chapterId: String? = nil) async {
        guard let service else { return }
        let request = state.open(chapterId)
        do throws(ModerationRequestError) {
            let chapter = try await service.chapter(novelId: novelId, chapterId: request.chapterId)
            guard !Task.isCancelled else { return }
            state.receive(chapter, for: request)
        } catch {
            // A cancelled load (the screen went away) opens again on return.
            if !Task.isCancelled { state.fail(error.error, for: request) }
        }
    }
}

/// A published chapter as readers see it, with Previous and Next. Only
/// published text is served; drafts never are.
struct AdminChapterView: View {
    let model: AppModel
    @State private var reader: AdminChapterModel

    init(model: AppModel, novelId: String, chapterId: String) {
        self.model = model
        _reader = State(initialValue: AdminChapterModel(
            novelId: novelId, chapterId: chapterId, service: model.moderation
        ))
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Color.clear.frame(height: 0).id("top")
                    switch reader.state.phase {
                    case .loading:
                        LoadingStateView(label: String(localized: "Loading chapter…"))
                    case .error(.notFound):
                        EmptyStateView(
                            systemImage: "doc.questionmark",
                            title: String(localized: "Chapter not found"),
                            message: String(localized: """
                                This chapter is not published, or the novel is not available to administrators.
                                """)
                        )
                        .accessibilityIdentifier("admin.chapter.notFound")
                    case .error(let error):
                        ErrorStateView(title: String(localized: "Could not load this chapter"), error: error) {
                            Task { await reader.open() }
                        }
                    case .ready:
                        if let chapter = reader.state.chapter {
                            content(chapter) { id in
                                proxy.scrollTo("top", anchor: .top)
                                // The route follows, so a rebuilt screen opens this chapter.
                                if case .chapter(let novelId, _)? = model.adminPath.last {
                                    let route = AdminRoute.chapter(novelId: novelId, chapterId: id)
                                    model.adminPath[model.adminPath.count - 1] = route
                                }
                                Task { await reader.open(id) }
                            }
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
                .frame(maxWidth: 720)
                .frame(maxWidth: .infinity)
            }
        }
        .background(Color.Theme.background)
        .navigationTitle(Text(verbatim: reader.state.chapter?.novelTitle ?? ""))
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if reader.state.chapter == nil { await reader.open() }
        }
    }

    @ViewBuilder
    private func content(_ chapter: ChapterContent, open: @escaping (String) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: String(localized: "Chapter \(chapter.number) of \(chapter.totalPublishedChapters)",
                locale: .app))
                .font(.app(.caption, weight: .semibold))
                .foregroundStyle(Color.Theme.textSecondary)
            Text(verbatim: chapter.title)
                .font(.app(.title2, weight: .semibold))
                .foregroundStyle(Color.Theme.textPrimary)
                .accessibilityAddTraits(.isHeader)
        }
        .accessibilityElement(children: .combine)
        if chapter.body.isEmpty {
            Text("This chapter has no text.")
                .foregroundStyle(Color.Theme.textSecondary)
        } else {
            Text(verbatim: chapter.body)
                .font(.app(.body))
                .lineSpacing(6)
                .foregroundStyle(Color.Theme.textPrimary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        ViewThatFits(in: .horizontal) {
            HStack { navigation(chapter, open: open) }
            VStack(alignment: .leading, spacing: 8) { navigation(chapter, open: open) }
        }
        .padding(.top, 8)
    }

    @ViewBuilder
    private func navigation(_ chapter: ChapterContent, open: @escaping (String) -> Void) -> some View {
        if let previous = chapter.previousChapterId {
            Button { open(previous) } label: {
                Label("Previous chapter", systemImage: "chevron.left")
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("admin.chapter.previous")
        }
        Spacer(minLength: 0)
        if let next = chapter.nextChapterId {
            Button { open(next) } label: {
                Label("Next chapter", systemImage: "chevron.right")
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("admin.chapter.next")
        }
    }
}
