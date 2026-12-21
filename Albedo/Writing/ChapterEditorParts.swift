import AlbedoKit
import SwiftUI

/// "Unsaved text found on this device" with Restore and Discard.
struct RestoreCopyNotice: View {
    let copy: LocalDraft
    let serverUpdatedAt: String?
    let restore: () -> Void
    let discard: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Unsaved text found on this device")
                .font(.app(.subheadline, weight: .semibold))
                .foregroundStyle(Color.Theme.warning)
            Text(verbatim: description)
                .font(.app(.subheadline))
                .foregroundStyle(Color.Theme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button("Restore it", action: restore)
                    .buttonStyle(.borderedProminent)
                    .tint(Color.Theme.primary)
                    .accessibilityIdentifier("editor.restore")
                Button("Discard copy", action: discard)
                    .buttonStyle(.bordered)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.Theme.warning.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.Theme.warning.opacity(0.5), lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("editor.copy")
    }

    private var description: String {
        let time = copy.storedAt.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: .app))
        let words = WriterFormat.words(WordCount.count(copy.body))
        var text = String(localized: "A copy from \(time) (\(words)) was not saved to the server.", locale: .app)
        if let base = copy.baseUpdatedAt, let serverUpdatedAt, base != serverUpdatedAt {
            text += " " + String(localized: "The chapter was also saved elsewhere after that copy was made.")
        }
        return text
    }
}

/// Both versions after a `409`, and the writer's choice.
struct ConflictSheet: View {
    let editor: ChapterEditorModel

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("""
                        Another device or browser saved this chapter after you opened it, so your latest \
                        changes were not saved. Choose which text to keep.
                        """)
                        .foregroundStyle(Color.Theme.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    version(
                        heading: String(localized: "Saved elsewhere"),
                        detail: editor.conflictVersion.map { savedDetail($0) },
                        text: editor.conflictVersion?.body
                    )
                    version(
                        heading: String(localized: "Your text"),
                        detail: WriterFormat.words(editor.wordCount) + " · " + String(localized: "not saved"),
                        text: editor.body
                    )
                    Text("If you load the saved version, your text stays on this device and you can restore it.")
                        .font(.app(.footnote))
                        .foregroundStyle(Color.Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Keep my text", action: editor.keepMyText)
                        .buttonStyle(PrimaryButtonStyle())
                        .accessibilityIdentifier("conflict.keep")
                    Button("Load the saved version", action: editor.loadSavedVersion)
                        .frame(maxWidth: .infinity)
                        .accessibilityIdentifier("conflict.load")
                }
                .padding(16)
            }
            .background(Color.Theme.background)
            .navigationTitle(Text("This chapter was changed somewhere else"))
            .navigationBarTitleDisplayMode(.inline)
        }
        .interactiveDismissDisabled()
    }

    private func savedDetail(_ draft: ChapterDraft) -> String {
        var parts = [WriterFormat.words(WordCount.count(draft.body))]
        if let time = WriterFormat.dateTime(draft.updatedAt) { parts.append(time) }
        return parts.joined(separator: " · ")
    }

    private func version(heading: String, detail: String?, text: String?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: heading).font(.app(.headline)).foregroundStyle(Color.Theme.textPrimary)
            if let detail {
                Text(verbatim: detail).font(.app(.caption)).foregroundStyle(Color.Theme.textSecondary)
            }
            if let text {
                ScrollView {
                    Text(verbatim: text.isEmpty ? " " : text)
                        .font(.reading(.callout))
                        .foregroundStyle(Color.Theme.textPrimary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
                .frame(maxHeight: 180)
                .padding(10)
                .background(Color.Theme.raisedSurface, in: RoundedRectangle(cornerRadius: 10))
            } else {
                ProgressView().accessibilityLabel(Text("Loading the saved version…"))
            }
        }
    }
}
