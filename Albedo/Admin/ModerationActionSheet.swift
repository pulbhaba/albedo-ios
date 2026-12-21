import AlbedoKit
import SwiftUI

/// Confirms Take down (with the reason the author sees), Change reason or
/// Restore. A refused action keeps the sheet open with its reason.
struct ModerationActionSheet: View {
    let title: String
    let dialog: ModeratedNovelState.Dialog
    let state: ModeratedNovelState
    let model: AdminNovelModel

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(verbatim: sheetTitle)
                        .appFont(.headline)
                        .foregroundStyle(Color.Theme.textPrimary)
                        .accessibilityAddTraits(.isHeader)
                    Text(verbatim: explanation)
                        .appFont(.subheadline)
                        .foregroundStyle(Color.Theme.textSecondary)
                }
                if case .takedown(let draft) = dialog {
                    reasonSection(draft)
                }
                if let error = state.actionError {
                    Section {
                        NoticeView(tone: .error, title: failureTitle, message: error.adminMessage)
                            .accessibilityIdentifier("admin.moderation.error")
                    }
                }
            }
            .navigationTitle(Text(verbatim: confirmLabel))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { model.dismissDialog() }
                        .disabled(state.isActing)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if state.isActing {
                        ProgressView()
                    } else {
                        Button(confirmLabel) { model.confirm() }
                            .accessibilityIdentifier("admin.moderation.confirm")
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .interactiveDismissDisabled(state.isActing)
    }

    private func reasonSection(_ draft: TakedownDraft) -> some View {
        Section {
            TextField(text: Binding { draft.reason } set: { model.editReason($0) }, axis: .vertical) {
                Text("For example: copied from another author’s work")
            }
            .lineLimit(3...10)
            .disabled(state.isActing)
            .accessibilityIdentifier("admin.moderation.reason")
        } header: {
            Text("Reason shown to the author").appFont(.footnote)
        } footer: {
            if let problem = draft.problem {
                Text(verbatim: problem.text)
                    .appFont(.footnote)
                    .foregroundStyle(Color.Theme.error)
                    .accessibilityIdentifier("admin.moderation.reason.error")
            } else {
                let length = AdminRules.length(AdminRules.trimmed(draft.reason))
                let limit = ModerationRules.maxReason
                Text(verbatim: "\(length.formatted(.number.locale(.app))) / \(limit.formatted(.number.locale(.app)))")
                    .appFont(.footnote)
                    .accessibilityLabel(Text(verbatim: String(localized: "\(length) of \(limit) characters",
                        locale: .app)))
            }
        }
    }

    private var isChanging: Bool {
        if case .takedown(let draft) = dialog { return draft.changing }
        return false
    }

    private var sheetTitle: String {
        if case .restore = dialog { return String(localized: "Restore \(title)?", locale: .app) }
        if isChanging { return String(localized: "Change the takedown reason") }
        return String(localized: "Take down \(title)?", locale: .app)
    }

    private var explanation: String {
        switch dialog {
        case .takedown:
            String(localized: """
                Readers lose access at once. The author sees the reason on their novel and cannot publish \
                until an administrator restores it.
                """)
        case .restore:
            String(localized: """
                Readers can open the novel and its published chapters again, and it returns to the catalog \
                and to readers’ libraries. The author can publish again.
                """)
        }
    }

    private var confirmLabel: String {
        if case .restore = dialog { return String(localized: "Restore") }
        if isChanging { return String(localized: "Save reason") }
        return String(localized: "Take down")
    }

    private var failureTitle: String {
        switch dialog {
        case .takedown: String(localized: "The novel could not be taken down.")
        case .restore: String(localized: "The novel could not be restored.")
        }
    }
}
