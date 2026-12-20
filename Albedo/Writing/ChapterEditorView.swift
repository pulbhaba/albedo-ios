import AlbedoKit
import SwiftUI

extension AutosaveState.Label {
    var text: String {
        switch self {
        case .saving: String(localized: "Saving…")
        case .saved(let date):
            String(localized: "Saved \(EditorFormat.time(date))")
        case .offline: String(localized: "Offline – retrying")
        case .conflict: String(localized: "Conflict")
        case .notSaved: String(localized: "Not saved")
        case .unsaved: String(localized: "Unsaved changes")
        case .allSaved: String(localized: "All changes saved")
        }
    }

    var color: Color {
        switch self {
        case .saved: Color.Theme.success
        case .offline: Color.Theme.warning
        case .conflict, .notSaved: Color.Theme.error
        case .saving, .unsaved, .allSaved: Color.Theme.textSecondary
        }
    }
}

/// The chapter editor: title and body with autosave, the save status, a
/// restore offer for unsaved text, conflict handling, publish and unpublish,
/// and a guard that saves before leaving.
struct ChapterEditorView: View {
    let model: AppModel
    @State private var editor: ChapterEditorModel
    @State private var asksToLeave = false
    @State private var isLeaving = false
    @FocusState private var titleFocused: Bool
    @Environment(\.scenePhase) private var scenePhase

    init(model: AppModel, novelId: String, chapterId: String) {
        self.model = model
        _editor = State(initialValue: ChapterEditorModel(
            novelId: novelId, chapterId: chapterId, service: model.manuscripts,
            username: model.session?.username ?? ""
        ))
    }

    var body: some View {
        content
            .background(Color.Theme.background)
            .navigationTitle(Text(verbatim: editor.position.map {
                String(localized: "Chapter \($0.number) of \($0.total)", locale: .app)
            } ?? ""))
            .navigationBarTitleDisplayMode(.inline)
            .navigationBarBackButtonHidden(true)
            .toolbar { toolbar }
            .task { await editor.load() }
            // Another tab or leaving: keep a copy and save; the saver stays usable on return.
            .onDisappear { editor.backgrounded() }
            .onChange(of: titleFocused) { _, focused in editor.titleFocusChanged(focused) }
            .onChange(of: scenePhase) { _, phase in
                if phase != .active { editor.backgrounded() }
            }
            .alert(Text("Leave without saving?"), isPresented: $asksToLeave) {
                Button("Leave", role: .destructive) { pop() }
                Button("Stay", role: .cancel) {}
            } message: {
                Text("""
                    Some changes are not saved to the server yet. A copy is kept on this device \
                    and offered when you come back.
                    """)
            }
            .alert(
                editor.pendingAction.map(confirmTitle) ?? "",
                isPresented: Binding { editor.pendingAction != nil } set: { if !$0 { editor.pendingAction = nil } },
                presenting: editor.pendingAction
            ) { action in
                Button(action == .unpublish ? String(localized: "Unpublish") : publishLabel,
                       role: action == .unpublish ? .destructive : nil) {
                    editor.confirm(action)
                }
                Button("Cancel", role: .cancel) {}
            } message: { action in
                Text(verbatim: confirmMessage(action))
            }
            .sheet(isPresented: Bindable(editor).showsConflict) {
                ConflictSheet(editor: editor)
            }
    }

    @ViewBuilder private var content: some View {
        switch editor.phase {
        case .loading:
            LoadingStateView(label: String(localized: "Opening chapter…"))
                .frame(maxHeight: .infinity)
        case .failed(let error):
            ErrorStateView(title: String(localized: "Unable to open this chapter"), error: error) {
                Task { await editor.load() }
            }
            .accessibilityIdentifier("editor.error")
        case .ready:
            ready
        }
    }

    private var ready: some View {
        VStack(alignment: .leading, spacing: 10) {
            notices
            HStack(spacing: 12) {
                statusLine
                Spacer(minLength: 0)
                Text(verbatim: WriterFormat.words(editor.wordCount))
                    .font(.footnote)
                    .foregroundStyle(Color.Theme.textSecondary)
            }
            TextField(text: Binding { editor.title } set: { editor.setTitle($0) }) {
                Text("Chapter title")
            }
            .font(.system(.title2, design: .serif).weight(.semibold))
            .foregroundStyle(Color.Theme.textPrimary)
            .focused($titleFocused)
            .submitLabel(.next)
            .accessibilityIdentifier("editor.title")
            if let error = editor.titleError {
                Text(verbatim: error.isEmpty
                     ? String(localized: "This title cannot be saved. Use 255 characters or fewer.")
                     : error)
                    .font(.caption)
                    .foregroundStyle(Color.Theme.error)
                    .accessibilityIdentifier("editor.titleError")
            } else {
                Text(editor.titleIsBlank
                     ? String(localized: "Enter a title. The previous title is kept until you do.")
                     : String(localized: "Readers see title changes immediately, even before you publish."))
                    .font(.caption)
                    .foregroundStyle(editor.titleIsBlank ? Color.Theme.warning : Color.Theme.textSecondary)
            }
            if let chapter = editor.chapter {
                HStack(spacing: 8) {
                    BadgeView(text: chapter.state.label, color: chapter.state.color)
                    Text(verbatim: visibilityHint(chapter))
                        .font(.caption)
                        .foregroundStyle(Color.Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            TextEditor(text: Binding { editor.body } set: { editor.setBody($0) })
                .font(.system(.body, design: .serif))
                .lineSpacing(6)
                .scrollContentBackground(.hidden)
                .foregroundStyle(Color.Theme.textPrimary)
                .frame(maxHeight: .infinity)
                .accessibilityLabel(Text("Chapter text"))
                .accessibilityIdentifier("editor.body")
                .overlay(alignment: .topLeading) {
                    if editor.body.isEmpty {
                        Text("Start writing…")
                            .font(.system(.body, design: .serif))
                            .foregroundStyle(Color.Theme.textSecondary)
                            .padding(.top, 8)
                            .padding(.leading, 5)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .frame(maxWidth: 760)
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private var notices: some View {
        if let copy = editor.offeredCopy {
            RestoreCopyNotice(copy: copy, serverUpdatedAt: editor.chapter?.updatedAt,
                              restore: editor.restoreOfferedCopy, discard: editor.discardOfferedCopy)
        }
        if editor.unreadableCopies > 0 {
            HStack(alignment: .top) {
                NoticeView(tone: .warning, message: String(localized: """
                    A copy of unsaved text on this device could not be opened. It is kept; try again later.
                    """))
                Button("Try again", action: editor.retryUnreadableCopies).font(.footnote.weight(.semibold))
            }
            .accessibilityIdentifier("editor.unreadableCopy")
        }
        if let moderation = editor.novel?.moderation, editor.isTakenDown {
            TakedownNoticeView(moderation: moderation)
        }
        if case .error(let error) = editor.autosave.status {
            HStack(alignment: .top) {
                NoticeView(tone: .error, title: String(localized: "Not saved"),
                           message: error.writerMessage + " " + String(localized: "Your text is kept on this device."))
                Button("Try again", action: editor.saveNow).font(.footnote.weight(.semibold))
            }
            .accessibilityIdentifier("editor.saveError")
        }
        if let message = editor.message {
            NoticeView(tone: message.tone, message: message.text)
                .accessibilityIdentifier("editor.message")
        }
    }

    // MARK: Toolbar

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button { leave() } label: {
                HStack(spacing: 4) {
                    if isLeaving { ProgressView() } else { Image(systemName: "chevron.left") }
                    Text("Chapters")
                }
            }
            .disabled(isLeaving)
            .accessibilityIdentifier("editor.back")
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            if editor.phase == .ready, let chapter = editor.chapter {
                if let publish = chapter.publishAction {
                    Button(publish.label) { editor.request(publish.action) }
                        .disabled(editor.isBusy || editor.isTakenDown || editor.autosave.status == .conflict)
                        .accessibilityIdentifier("editor.publish")
                }
                Menu {
                    Button { editor.saveNow() } label: { Label("Save now", systemImage: "square.and.arrow.down") }
                    if chapter.status == .published {
                        Button(role: .destructive) { editor.request(.unpublish) } label: {
                            Label("Unpublish", systemImage: "eye.slash")
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel(Text("More chapter actions"))
            }
        }
    }

    private var statusLine: some View {
        let label = editor.autosave.label
        return Button {
            if label == .conflict { editor.showsConflict = true }
        } label: {
            HStack(spacing: 6) {
                Circle().fill(label.color).frame(width: 8, height: 8).accessibilityHidden(true)
                Text(verbatim: label.text).font(.footnote).foregroundStyle(label.color)
            }
        }
        .disabled(label != .conflict)
        .accessibilityLabel(Text(verbatim: label.text))
        .accessibilityAddTraits(.updatesFrequently)
        .accessibilityIdentifier("editor.status")
    }

    // MARK: Leaving

    /// Saves first; asks only when text could not be saved.
    private func leave() {
        isLeaving = true
        Task {
            let safe = await editor.prepareToLeave()
            isLeaving = false
            if safe { pop() } else { asksToLeave = true }
        }
    }

    private func pop() {
        let route = WriterRoute.chapter(novelId: editor.novelId, chapterId: editor.chapterId)
        if model.writerPath.last == route { model.writerPath.removeLast() }
    }
}

extension ChapterEditorView {
    // MARK: Text

    private var publishLabel: String {
        editor.chapter?.publishAction?.label ?? String(localized: "Publish")
    }

    private func visibilityHint(_ chapter: ManuscriptChapter) -> String {
        switch chapter.state {
        case .draft: String(localized: "Only you can see this chapter until you publish it.")
        case .changesNotPublished:
            String(localized: "Readers still see the published version. Publish changes when you are ready.")
        case .published: String(localized: "Readers see this text. New edits stay private until you publish them.")
        }
    }

    private func confirmTitle(_ action: ChapterAction) -> String {
        switch action {
        case .unpublish: String(localized: "Unpublish this chapter?")
        case .publishChanges: String(localized: "Publish your changes?")
        case .publish, .delete: String(localized: "Publish this chapter?")
        }
    }

    private func confirmMessage(_ action: ChapterAction) -> String {
        switch action {
        case .unpublish:
            return String(localized: """
                Readers can no longer open this chapter. Your text and its history are kept, \
                and you can publish it again later.
                """)
        case .publishChanges:
            return String(localized: """
                Readers will see the text in the editor now (\(WriterFormat.words(editor.wordCount))) \
                instead of the version they see today.
                """, locale: .app)
        case .publish, .delete:
            var parts = [String(localized: "Readers can open “\(editor.title)” right away.", locale: .app)]
            if editor.novel?.isPublished == false {
                parts.append(String(localized: "This also publishes the novel, so it appears in the catalog."))
            }
            parts.append(String(localized: """
                You can keep editing afterwards. \
                Readers see edits only after you publish the changes.
                """))
            return parts.joined(separator: " ")
        }
    }
}

enum EditorFormat {
    /// A time of day in the app's language.
    static func time(_ date: Date) -> String {
        WriterFormat.style(date, date: .omitted, time: .shortened)
    }
}
