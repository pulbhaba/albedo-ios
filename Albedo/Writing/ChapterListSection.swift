import AlbedoKit
import SwiftUI

extension NovelDashboardState.Notice {
    var tone: NoticeView.Tone {
        switch self {
        case .done, .moved: .success
        case .failed, .reorderFailed, .createFailed: .error
        }
    }

    var text: String {
        switch self {
        case .done(.publish, let title): String(localized: "“\(title)” is published. Readers see it now.", locale: .app)
        case .done(.publishChanges, let title):
            String(localized: "Changes to “\(title)” are published. Readers see them now.", locale: .app)
        case .done(.unpublish, let title): String(localized: "“\(title)” is unpublished and hidden from readers.",
            locale: .app)
        case .done(.delete, let title): String(localized: "“\(title)” was deleted.", locale: .app)
        case .failed(let action, let title, let failure): Self.failure(action, title: title, failure)
        case .moved(let title, let position): String(localized: "Moved “\(title)” to position \(position).",
            locale: .app)
        case .reorderFailed(let error):
            String(localized: "Could not save the new order. The previous order was restored.")
                + " " + error.writerMessage
        case .createFailed(let error): String(localized: "Could not create a chapter.") + " " + error.writerMessage
        }
    }

    private static func failure(_ action: ChapterAction, title: String, _ failure: ChapterActionFailure) -> String {
        switch failure {
        case .takenDown:
            return String(localized: """
                This novel was taken down by an administrator, so its chapters cannot be published until it is restored.
                """)
        case .blankTitle:
            return String(localized: "Give this chapter a title before publishing it.")
        case .blankBody:
            return String(localized: "Write some text in this chapter before publishing it.")
        case .other(let error):
            let lead = switch action {
            case .publish, .publishChanges: String(localized: "Could not publish “\(title)”.", locale: .app)
            case .unpublish: String(localized: "Could not unpublish “\(title)”.", locale: .app)
            case .delete: String(localized: "Could not delete “\(title)”.", locale: .app)
            }
            return lead + " " + error.writerMessage
        }
    }
}

/// The Chapters section: the notice of the last action, the empty state or
/// the chapter rows.
struct ChapterListSection: View {
    let page: NovelDashboardModel
    @Binding var pending: PendingChapterAction?
    let newChapter: () -> Void
    let open: (String) -> Void

    private var state: NovelDashboardState { page.state }

    var body: some View {
        if let notice = state.notice {
            HStack(alignment: .top) {
                NoticeView(tone: notice.tone, message: notice.text)
                Button { page.dismissNotice() } label: {
                    Image(systemName: "xmark").padding(6)
                }
                .accessibilityLabel(Text("Dismiss"))
            }
            .accessibilityIdentifier("dashboard.notice")
        }
        if state.chapters.isEmpty {
            EmptyStateView(
                systemImage: "square.and.pencil",
                title: String(localized: "No chapters yet"),
                message: String(localized: """
                    A new chapter opens in the editor. \
                    It stays a private draft until you publish it.
                    """)
            ) {
                Button("Write the first chapter", action: newChapter)
                    .buttonStyle(PrimaryButtonStyle())
                    .fixedSize()
                    .disabled(!state.isIdle)
            }
            .accessibilityIdentifier("dashboard.empty")
        } else {
            if state.chapters.count > 1 {
                Text("Use a chapter’s menu to move it. Readers see the new order at once.")
                    .font(.app(.footnote))
                    .foregroundStyle(Color.Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(Array(state.chapters.enumerated()), id: \.element.chapterId) { index, chapter in
                ManuscriptChapterRow(
                    chapter: chapter,
                    index: index,
                    count: state.chapters.count,
                    isBusy: state.busyChapterId == chapter.chapterId,
                    canAct: state.isIdle,
                    isTakenDown: state.isTakenDown,
                    ask: { pending = PendingChapterAction(action: $0, chapter: chapter) },
                    edit: { open(chapter.chapterId) },
                    move: { page.move(from: index, to: $0) }
                )
            }
        }
    }
}

/// One chapter: number, title, state, words and dates, the publish action
/// and a menu with the others. Every control names the chapter for VoiceOver.
private struct ManuscriptChapterRow: View {
    let chapter: ManuscriptChapter
    let index: Int
    let count: Int
    let isBusy: Bool
    let canAct: Bool
    let isTakenDown: Bool
    let ask: (ChapterAction) -> Void
    let edit: () -> Void
    let move: (Int) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button(action: edit) { summaryRow }
                .buttonStyle(.plain)
                .accessibilityHint(Text("Opens the chapter in the editor"))
                .accessibilityIdentifier("chapter.open.\(chapter.chapterId)")
            actionRow
        }
        .padding(12)
        .background(Color.Theme.surface, in: RoundedRectangle(cornerRadius: ThemeTokens.cornerRadius))
        .accessibilityElement(children: .contain)
        // Offered only when the move is possible now.
        .accessibilityActions {
            if canAct, index > 0 {
                Button("Move up") { move(index - 1) }
            }
            if canAct, index + 1 < count {
                Button("Move down") { move(index + 1) }
            }
        }
        .accessibilityIdentifier("chapter.\(chapter.chapterId)")
    }

    private var summaryRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(verbatim: "\(index + 1)")
                .font(.app(.subheadline).monospacedDigit())
                .foregroundStyle(Color.Theme.textSecondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: chapter.title)
                    .font(.app(.headline))
                    .foregroundStyle(Color.Theme.textPrimary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                BadgeView(text: chapter.state.label, color: chapter.state.color)
                Text(verbatim: WriterFormat.chapterLine(chapter))
                    .font(.app(.caption))
                    .foregroundStyle(Color.Theme.textSecondary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if isBusy { ProgressView() }
            Image(systemName: "chevron.right")
                .font(.app(.footnote, weight: .semibold))
                .foregroundStyle(Color.Theme.textSecondary)
                .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(verbatim: summary))
    }

    private var actionRow: some View {
        HStack(spacing: 10) {
            Button("Edit", action: edit)
                .buttonStyle(.bordered)
                .accessibilityLabel(Text(verbatim: String(localized: "Edit “\(chapter.title)”", locale: .app)))
            if let publish = chapter.publishAction {
                Button(publish.label) { ask(publish.action) }
                    .buttonStyle(.borderedProminent)
                    .tint(Color.Theme.primary)
                    .disabled(!canAct || isTakenDown)
                    .accessibilityLabel(Text(verbatim: publishLabel(publish)))
                    .accessibilityHint(isTakenDown
                        ? Text("Publishing is disabled while the novel is taken down.")
                        : Text(verbatim: ""))
                    .accessibilityIdentifier("chapter.publish.\(chapter.chapterId)")
            }
            Spacer(minLength: 0)
            menu
        }
    }

    private var summary: String {
        let number = String(localized: "Chapter \(index + 1)", locale: .app)
        return [number, chapter.title, chapter.state.label, WriterFormat.chapterLine(chapter)]
            .joined(separator: ", ")
    }

    private func publishLabel(_ action: PublishAction) -> String {
        switch action {
        case .publish: String(localized: "Publish “\(chapter.title)”", locale: .app)
        case .publishChanges: String(localized: "Publish changes to “\(chapter.title)”", locale: .app)
        }
    }

    private var menu: some View {
        Menu {
            Button { move(index - 1) } label: { Label("Move up", systemImage: "arrow.up") }
                .disabled(index == 0)
            Button { move(index + 1) } label: { Label("Move down", systemImage: "arrow.down") }
                .disabled(index + 1 >= count)
            if chapter.status == .published {
                Button { ask(.unpublish) } label: { Label("Unpublish", systemImage: "eye.slash") }
            }
            Button(role: .destructive) { ask(.delete) } label: { Label("Delete", systemImage: "trash") }
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.app(.title3))
                .frame(minWidth: 44, minHeight: 44)
        }
        .disabled(!canAct)
        .accessibilityLabel(Text(verbatim: String(localized: "Actions for “\(chapter.title)”", locale: .app)))
        .accessibilityIdentifier("chapter.menu.\(chapter.chapterId)")
    }
}
