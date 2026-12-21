import AlbedoKit
import SwiftUI

extension NovelFieldError {
    var text: String {
        switch self {
        case .titleRequired: String(localized: "Enter a title.")
        case .tooLong(let max): String(localized: "Use \(max) characters or fewer.", locale: .app)
        case .invalidURL: String(localized: "Use a full image address starting with http:// or https://.")
        case .tooManyGenres(let max): String(localized: "Choose up to \(max) genres.", locale: .app)
        case .tooManyTags(let max): String(localized: "Use up to \(max) tags.", locale: .app)
        case .tagTooLong(let max): String(localized: "Each tag must be \(max) characters or fewer.", locale: .app)
        case .isbnTaken: String(localized: "Another novel already uses this ISBN.")
        case .refused: String(localized: "This value was not accepted. Check it and try again.")
        }
    }
}

/// The genres the form offers, from `GET /genres`.
@MainActor
@Observable
final class GenreChoices {
    enum Phase: Equatable {
        case loading
        case failed
        case ready([Genre])
    }

    private(set) var phase = Phase.loading
    private let service: NovelsService?

    init(service: NovelsService?) {
        self.service = service
    }

    func load() async {
        guard let service else { return }
        if case .ready = phase { return }
        phase = .loading
        do throws(APIError) {
            phase = .ready(try await service.genres())
        } catch {
            if !Task.isCancelled { phase = .failed }
        }
    }
}

/// The novel form for New novel and the novel settings: title, synopsis,
/// cover URL, genres, tags, completion status and ISBN under More. Errors
/// show under their field.
struct NovelFormView<Extra: View>: View {
    @Binding var state: NovelFormState
    let genres: GenreChoices
    let submitLabel: String
    let submit: () -> Void
    @ViewBuilder var coverExtra: Extra

    @State private var showsMore = false
    @FocusState private var tagFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            field(.title, label: String(localized: "Title")) {
                TextField(text: binding(\.title, .title)) { Text("Title") }
                    .textInputAutocapitalization(.sentences)
                    .boxed(error: state.errors[.title] != nil)
                    .accessibilityIdentifier("novelForm.title")
            }
            synopsis
            field(.coverUrl, label: String(localized: "Cover image URL (optional)"),
                  hint: String(localized: "An uploaded image is shown instead of this address.")) {
                VStack(alignment: .leading, spacing: 10) {
                    coverExtra
                    TextField(text: binding(\.coverUrl, .coverUrl)) { Text(verbatim: "https://…") }
                        .keyboardType(.URL)
                        .textContentType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .boxed(error: state.errors[.coverUrl] != nil)
                        .accessibilityLabel(Text("Cover image URL"))
                        .accessibilityIdentifier("novelForm.coverUrl")
                }
            }
            genreField
            tagField
            field(.completionStatus, label: String(localized: "Completion status")) {
                Picker(selection: $state.form.completionStatus) {
                    ForEach(CompletionStatus.allCases, id: \.self) { status in
                        Text(verbatim: status.label).tag(status)
                    }
                } label: {
                    Text("Completion status")
                }
                .pickerStyle(.menu)
                .tint(Color.Theme.link)
                .accessibilityIdentifier("novelForm.completion")
            }
            DisclosureGroup(isExpanded: $showsMore) {
                field(.isbn, label: "ISBN",
                      hint: String(localized: "Only if the novel also has a print or ebook edition.")) {
                    TextField(text: binding(\.isbn, .isbn)) { Text("ISBN") }
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .boxed(error: state.errors[.isbn] != nil)
                        .accessibilityIdentifier("novelForm.isbn")
                }
                .padding(.top, 8)
            } label: {
                Text("More")
                    .font(.app(.subheadline, weight: .medium))
                    .foregroundStyle(Color.Theme.textPrimary)
            }
            .tint(Color.Theme.link)
            if let error = state.generalError {
                NoticeView(tone: .error, message: error.writerMessage)
                    .accessibilityIdentifier("novelForm.error")
            }
            Button(action: submit) {
                HStack(spacing: 8) {
                    if state.isSaving { ProgressView() }
                    Text(verbatim: submitLabel)
                }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(!state.canSubmit)
            .accessibilityIdentifier("novelForm.submit")
        }
        .onChange(of: state.errors[.isbn]) { _, error in
            if error != nil { showsMore = true }
        }
        .onAppear { showsMore = showsMore || !state.form.isbn.isEmpty }
        .task { await genres.load() }
    }

    // MARK: Fields

    private var synopsis: some View {
        field(.synopsis, label: String(localized: "Synopsis (optional)"),
              hint: synopsisCount) {
            TextField(text: binding(\.synopsis, .synopsis), axis: .vertical) {
                Text("What is the story about? Readers see this on the novel page.")
            }
            .lineLimit(4...12)
            .boxed(error: state.errors[.synopsis] != nil)
            .accessibilityLabel(Text("Synopsis"))
            .accessibilityIdentifier("novelForm.synopsis")
        }
    }

    private var synopsisCount: String {
        String(localized: "\(state.form.synopsis.unicodeScalars.count) of \(NovelForm.maxSynopsisLength)", locale: .app)
    }

    @ViewBuilder private var genreField: some View {
        field(.genres, label: String(localized: "Genres (up to \(NovelForm.maxGenres))", locale: .app)) {
            switch genres.phase {
            case .loading:
                ProgressView().accessibilityLabel(Text("Loading genres…"))
            case .failed:
                VStack(alignment: .leading, spacing: 6) {
                    Text("Genres could not be loaded. You can add them later in the novel settings.")
                        .font(.app(.footnote))
                        .foregroundStyle(Color.Theme.warning)
                    Button("Try again") { Task { await genres.load() } }
                        .font(.app(.footnote, weight: .semibold))
                }
            case .ready(let list) where list.isEmpty:
                Text("No genres are available yet. You can choose genres later in the novel settings.")
                    .font(.app(.footnote))
                    .foregroundStyle(Color.Theme.textSecondary)
            case .ready(let list):
                ChipFlow(items: list.map { ($0.slug, $0.name) }) { slug, name in
                    let selected = state.form.genres.contains(slug)
                    Button {
                        state.form.toggleGenre(slug)
                        state.edited(.genres)
                    } label: {
                        Chip(text: name, selected: selected)
                    }
                    .buttonStyle(.plain)
                    .disabled(!selected && state.form.genres.count >= NovelForm.maxGenres)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .accessibilityIdentifier("novelForm.genre.\(slug)")
                }
            }
        }
    }

    private var tagField: some View {
        let full = state.form.tags.count >= NovelForm.maxTags
        return field(.tags, label: String(localized: "Tags (\(state.form.tags.count) of \(NovelForm.maxTags))",
            locale: .app),
                     hint: String(localized: "Readers can search by tag. Separate tags with Return or a comma.")) {
            VStack(alignment: .leading, spacing: 8) {
                if !state.form.tags.isEmpty {
                    ChipFlow(items: state.form.tags.map { ($0, $0) }) { tag, _ in
                        Button {
                            state.form.removeTag(tag)
                            state.edited(.tags)
                        } label: {
                            Chip(text: tag, selected: true, removable: true)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text("Remove tag \(tag)"))
                    }
                }
                TextField(text: $state.tagInput) {
                    Text(full
                         ? String(localized: "Tag limit reached")
                         : String(localized: "Type a tag and press Return"))
                }
                .disabled(full)
                .focused($tagFocused)
                .submitLabel(.done)
                .onSubmit { state.commitTag() }
                .onChange(of: state.tagInput) { _, value in
                    if value.contains(",") { state.commitTag() }
                }
                // Leaving the field adds the typed tag, as Save does.
                .onChange(of: tagFocused) { _, focused in
                    if !focused { state.commitTag() }
                }
                .boxed(error: state.errors[.tags] != nil)
                .accessibilityIdentifier("novelForm.tags")
            }
        }
    }

    private func binding(_ path: WritableKeyPath<NovelForm, String>, _ field: NovelFormField) -> Binding<String> {
        Binding {
            state.form[keyPath: path]
        } set: { value in
            state.form[keyPath: path] = value
            state.edited(field)
        }
    }

    private func field<Content: View>(
        _ field: NovelFormField,
        label: String,
        hint: String? = nil,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: label)
                .font(.app(.subheadline, weight: .medium))
                .foregroundStyle(Color.Theme.textPrimary)
                .accessibilityAddTraits(.isHeader)
            content()
            if let error = state.errors[field] {
                Text(verbatim: error.text)
                    .font(.app(.footnote))
                    .foregroundStyle(Color.Theme.error)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("novelForm.\(field.rawValue).error")
            } else if let hint {
                Text(verbatim: hint)
                    .font(.app(.footnote))
                    .foregroundStyle(Color.Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

extension NovelFormView where Extra == EmptyView {
    init(state: Binding<NovelFormState>, genres: GenreChoices, submitLabel: String, submit: @escaping () -> Void) {
        self.init(state: state, genres: genres, submitLabel: submitLabel, submit: submit) { EmptyView() }
    }
}

extension View {
    /// The bordered box of a text input, red when the field has an error.
    func boxed(error: Bool) -> some View {
        padding(12)
            .foregroundStyle(Color.Theme.textPrimary)
            .background(Color.Theme.raisedSurface, in: RoundedRectangle(cornerRadius: 10))
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(error ? Color.Theme.error : Color.Theme.border, lineWidth: 1)
            )
    }
}

/// A selectable capsule.
struct Chip: View {
    let text: String
    let selected: Bool
    var removable = false

    var body: some View {
        HStack(spacing: 4) {
            Text(verbatim: text)
            if removable {
                Image(systemName: "xmark").font(.app(.caption2, weight: .bold)).accessibilityHidden(true)
            }
        }
        .font(.app(.subheadline))
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .foregroundStyle(selected ? Color.Theme.textPrimary : Color.Theme.textSecondary)
        .background(selected ? Color.Theme.primary.opacity(0.35) : Color.Theme.raisedSurface, in: Capsule())
        .overlay(Capsule().stroke(selected ? Color.Theme.link : Color.Theme.border, lineWidth: 1))
    }
}

/// Chips laid out in rows that wrap.
struct ChipFlow<Chip: View>: View {
    let items: [(String, String)]
    @ViewBuilder let chip: (String, String) -> Chip

    var body: some View {
        FlowLayout(spacing: 8) {
            ForEach(items, id: \.0) { item in
                chip(item.0, item.1)
            }
        }
    }
}

/// Places subviews left to right, starting a new row when one does not fit.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let height = rows.last.map { $0.top + $0.height } ?? 0
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for row in arrange(width: bounds.width, subviews: subviews) {
            var originX = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                let origin = CGPoint(x: originX, y: bounds.minY + row.top)
                subviews[index].place(at: origin, proposal: ProposedViewSize(size))
                originX += size.width + spacing
            }
        }
    }

    private struct Row {
        var indices: [Int] = []
        var top: CGFloat = 0
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var current = Row()
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let needed = current.indices.isEmpty ? size.width : current.width + spacing + size.width
            if needed > width, !current.indices.isEmpty {
                rows.append(current)
                current = Row(top: current.top + current.height + spacing)
            }
            current.width = current.indices.isEmpty ? size.width : current.width + spacing + size.width
            current.height = max(current.height, size.height)
            current.indices.append(index)
        }
        if !current.indices.isEmpty { rows.append(current) }
        return rows
    }
}
