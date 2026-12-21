import AlbedoKit
import SwiftUI

/// Add a genre: the name, the slug that follows it until edited, and Add.
struct AddGenreCard: View {
    let state: GenresState
    let model: AdminGenresModel

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 4) {
                Text("Add a genre")
                    .font(.app(.headline))
                    .foregroundStyle(Color.Theme.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Text("New genres appear at the end of the list. The slug is permanent.")
                    .font(.app(.footnote))
                    .foregroundStyle(Color.Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            GenreField(
                label: String(localized: "Name"),
                prompt: String(localized: "Slice of Life"),
                text: Binding { state.form.name } set: { model.editName($0) },
                error: state.form.nameError,
                identifier: "admin.genre.name"
            )
            GenreField(
                label: String(localized: "Slug"),
                prompt: "slice-of-life",
                text: Binding { state.form.slug } set: { model.editSlug($0) },
                error: state.form.slugError,
                hint: String(localized: "Lower-case letters and digits, with hyphens between words."),
                identifier: "admin.genre.slug"
            )
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            if let error = state.form.formError {
                NoticeView(tone: .error, title: String(localized: "The genre could not be added."),
                           message: error.adminMessage)
            }
            Button { model.add() } label: {
                HStack(spacing: 8) {
                    if state.isAdding { ProgressView() }
                    Text("Add genre")
                }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(state.isAdding)
            .accessibilityIdentifier("admin.genre.add")
        }
    }
}

/// A labelled text field with its error or hint below.
private struct GenreField: View {
    let label: String
    let prompt: String
    @Binding var text: String
    let error: GenreFieldError?
    var hint: String?
    let identifier: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: label)
                .font(.app(.subheadline, weight: .medium))
                .foregroundStyle(Color.Theme.textPrimary)
            TextField(text: $text, prompt: Text(verbatim: prompt)) { Text(verbatim: label) }
                .padding(12)
                .background(Color.Theme.raisedSurface, in: RoundedRectangle(cornerRadius: 10))
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .stroke(error == nil ? Color.Theme.border : Color.Theme.error, lineWidth: 1)
                )
                .foregroundStyle(Color.Theme.textPrimary)
                .accessibilityIdentifier(identifier)
            if let error {
                Text(verbatim: error.text)
                    .font(.app(.footnote))
                    .foregroundStyle(Color.Theme.error)
                    .accessibilityIdentifier("\(identifier).error")
            } else if let hint {
                Text(verbatim: hint)
                    .font(.app(.footnote))
                    .foregroundStyle(Color.Theme.textSecondary)
            }
        }
    }
}

/// A genre: name, slug, how many novels use it, Rename and Retired.
struct GenreRow: View {
    let genre: ModerationGenre
    let state: GenresState
    let model: AdminGenresModel

    private var isBusy: Bool { state.busy.contains(genre.slug) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let rename = state.renaming, rename.slug == genre.slug {
                renameEditor(rename)
            } else {
                summary
            }
            Toggle(isOn: Binding { genre.retired } set: { model.setRetired(genre.slug, retired: $0) }) {
                Text("Retired")
                    .font(.app(.subheadline))
                    .foregroundStyle(Color.Theme.textPrimary)
            }
            .tint(Color.Theme.warning)
            .disabled(isBusy)
            .accessibilityLabel(Text(verbatim: String(localized: "\(genre.name) retired", locale: .app)))
            .accessibilityIdentifier("admin.genre.\(genre.slug).retired")
            if isBusy {
                ProgressView().frame(maxWidth: .infinity, alignment: .leading)
            }
            if let failure = state.rowError, failure.slug == genre.slug {
                NoticeView(tone: .error, title: String(localized: "The change could not be saved."),
                           message: failure.error == .notFound
                               ? String(localized: "This genre no longer exists. The list was reloaded.")
                               : failure.error.adminMessage)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.Theme.surface, in: RoundedRectangle(cornerRadius: ThemeTokens.cornerRadius))
        .accessibilityIdentifier("admin.genre.\(genre.slug)")
    }

    private var summary: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(verbatim: genre.name)
                        .font(.app(.headline))
                        .foregroundStyle(Color.Theme.textPrimary)
                    if genre.retired {
                        BadgeView(text: String(localized: "Retired"), color: Color.Theme.warning)
                    }
                }
                Text(verbatim: genre.slug)
                    .font(.caption.monospaced())
                    .foregroundStyle(Color.Theme.textSecondary)
                Text(verbatim: ModerationFormat.usedBy(genre.novelCount))
                    .font(.app(.caption))
                    .foregroundStyle(Color.Theme.textSecondary)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 8)
            Button("Rename") { model.startRename(genre.slug) }
                .disabled(isBusy || state.renaming != nil)
                .accessibilityLabel(Text(verbatim: String(localized: "Rename \(genre.name)", locale: .app)))
                .accessibilityIdentifier("admin.genre.\(genre.slug).rename")
        }
    }

    private func renameEditor(_ rename: GenreRename) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            GenreField(
                label: String(localized: "New name for \(genre.name)", locale: .app),
                prompt: genre.name,
                text: Binding { rename.name } set: { model.editRename($0) },
                error: rename.error,
                identifier: "admin.genre.\(genre.slug).newName"
            )
            HStack(spacing: 10) {
                Button("Save") { model.saveRename() }
                    .buttonStyle(.borderedProminent)
                    .disabled(isBusy)
                    .accessibilityIdentifier("admin.genre.\(genre.slug).save")
                Button("Cancel") { model.cancelRename() }
                    .buttonStyle(.bordered)
                    .disabled(isBusy)
            }
        }
    }
}
