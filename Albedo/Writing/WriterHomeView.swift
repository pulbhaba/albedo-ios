import AlbedoKit
import Observation
import SwiftUI

/// The My novels screen's state; the rules live in `WriterHomeState`.
@MainActor
@Observable
final class WriterHomeModel {
    private(set) var state = WriterHomeState()
    private let service: ManuscriptsService?

    init(service: ManuscriptsService?) {
        self.service = service
    }

    /// Loads the writer's novels; rows on screen stay until the answer arrives.
    func load() async {
        guard let service else { return }
        let request = state.load()
        do throws(ManuscriptRequestError) {
            let items = try await service.manuscripts()
            guard !Task.isCancelled else { return state.cancel(request) }
            state.receive(items, for: request)
        } catch {
            // Leaving the screen or a newer refresh cancelled it: not a failure.
            if Task.isCancelled {
                state.cancel(request)
            } else {
                state.fail(error.error, for: request)
            }
        }
    }
}

/// My novels: the writer's novels with their state, and New novel.
struct WriterHomeView: View {
    let model: AppModel
    @State private var home: WriterHomeModel

    init(model: AppModel) {
        self.model = model
        _home = State(initialValue: WriterHomeModel(service: model.manuscripts))
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                Text("Write chapter by chapter. Drafts stay private until you publish them.")
                    .font(.app(.subheadline))
                    .foregroundStyle(Color.Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if home.state.phase == .ready, let error = home.state.refreshError {
                    NoticeView(tone: .warning, title: String(localized: "Could not refresh your novels"),
                               message: error.writerMessage)
                        .accessibilityIdentifier("writer.refreshError")
                }
                content
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
        }
        .refreshable { await home.load() }
        // Every appearance loads again, so changes made on a novel's page show on return.
        .task { await home.load() }
        .toolbar {
            if home.state.phase == .ready {
                ToolbarItem(placement: .primaryAction) {
                    Button { newNovel() } label: {
                        Label("New novel", systemImage: "plus")
                    }
                    .accessibilityIdentifier("writer.new")
                }
            }
        }
        .writerDestinations(model: model)
    }

    @ViewBuilder private var content: some View {
        switch home.state.phase {
        case .loading:
            LoadingStateView(label: String(localized: "Loading your novels…"))
                .accessibilityIdentifier("writer.loading")
        case .error(let error):
            ErrorStateView(title: String(localized: "Unable to load your novels"), error: error) {
                Task { await home.load() }
            }
            .accessibilityIdentifier("writer.error")
        case .empty:
            WriterEmptyView(create: newNovel)
        case .ready:
            ForEach(home.state.items) { novel in
                WriterNovelRow(novel: novel, model: model)
            }
        }
    }

    private func newNovel() {
        // A second tap before the push lands opens the form once.
        guard model.writerPath.last != .newNovel else { return }
        model.writerPath.append(.newNovel)
    }
}

/// "Start your first novel" with the three steps.
private struct WriterEmptyView: View {
    let create: () -> Void

    private let steps: [(String, String)] = [
        (String(localized: "Set up the novel"),
         String(localized: "Title, synopsis, cover, genres, and tags. You can change them any time.")),
        (String(localized: "Write chapters"),
         String(localized: "A new chapter opens in an editor that saves as you type.")),
        (String(localized: "Publish"),
         String(localized: """
            Readers see a chapter once you publish it. \
            Edits stay private until you publish the changes.
            """))
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Start your first novel")
                .font(.app(.title3, weight: .semibold))
                .foregroundStyle(Color.Theme.textPrimary)
            Text("Serial fiction, one chapter at a time. Here is how it works:")
                .font(.app(.subheadline))
                .foregroundStyle(Color.Theme.textSecondary)
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: String(localized: "Step \(index + 1)", locale: .app))
                        .font(.app(.caption, weight: .semibold))
                        .foregroundStyle(Color.Theme.link)
                    Text(verbatim: step.0)
                        .font(.app(.headline))
                        .foregroundStyle(Color.Theme.textPrimary)
                    Text(verbatim: step.1)
                        .font(.app(.subheadline))
                        .foregroundStyle(Color.Theme.textSecondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(Color.Theme.surface, in: RoundedRectangle(cornerRadius: ThemeTokens.cornerRadius))
                .accessibilityElement(children: .combine)
            }
            Button("Create your first novel", action: create)
                .buttonStyle(PrimaryButtonStyle())
                .accessibilityIdentifier("writer.createFirst")
        }
        .padding(.vertical, 8)
        .accessibilityIdentifier("writer.empty")
    }
}

/// A novel on My novels: cover, title, Draft or Published, Taken down,
/// chapter counts and the last update. Tapping opens the novel's page.
private struct WriterNovelRow: View {
    let novel: Manuscript
    let model: AppModel

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        NavigationLink(value: WriterRoute.novel(id: novel.id)) {
            HStack(alignment: .top, spacing: 14) {
                if !dynamicTypeSize.isAccessibilitySize {
                    ManuscriptCoverView(novel: novel, model: model)
                        .frame(width: 64)
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text(verbatim: novel.title)
                        .font(.app(.headline))
                        .foregroundStyle(Color.Theme.textPrimary)
                        .multilineTextAlignment(.leading)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                    WrappingBadges(novel: novel)
                    Text(verbatim: WriterFormat.counts(published: novel.publishedChapterCount,
                                                       drafts: novel.draftChapterCount))
                        .font(.app(.caption))
                        .foregroundStyle(Color.Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let updated = NovelFormat.updated(novel.updatedAt) {
                        Text(verbatim: updated)
                            .font(.app(.caption))
                            .foregroundStyle(Color.Theme.textSecondary)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.app(.footnote, weight: .semibold))
                    .foregroundStyle(Color.Theme.textSecondary)
                    .padding(.top, 4)
                    .accessibilityHidden(true)
            }
            .padding(12)
            .background(Color.Theme.surface, in: RoundedRectangle(cornerRadius: ThemeTokens.cornerRadius))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint(Text("Opens the novel’s chapters and settings"))
        .accessibilityIdentifier("writer.novel.\(novel.id)")
    }
}

/// Draft or Published, the completion status and Taken down, wrapping when they do not fit.
struct WrappingBadges: View {
    let novel: Manuscript

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) { badges }
            VStack(alignment: .leading, spacing: 4) { badges }
        }
    }

    @ViewBuilder private var badges: some View {
        BadgeView(text: novel.statusLabel, color: novel.isPublished ? Color.Theme.success : Color.Theme.textSecondary)
        if novel.isTakenDown {
            BadgeView(text: String(localized: "Taken down"), color: Color.Theme.error)
        }
        if let status = novel.completionStatus {
            BadgeView(text: status.label, color: status.color)
        }
    }
}
