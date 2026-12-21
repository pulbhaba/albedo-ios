import AlbedoKit
import SwiftUI

/// New novel: the novel form; once created, its page replaces this screen.
struct NewNovelView: View {
    let model: AppModel
    @State private var form = NovelFormState()
    @State private var genres: GenreChoices

    init(model: AppModel) {
        self.model = model
        _genres = State(initialValue: GenreChoices(service: model.novels))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("""
                    A novel stays a private draft until you publish its first chapter. \
                    You can upload a cover image once it is created.
                    """)
                    .font(.app(.subheadline))
                    .foregroundStyle(Color.Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                NovelFormView(
                    state: $form,
                    genres: genres,
                    submitLabel: form.isSaving ? String(localized: "Creating…") : String(localized: "Create novel"),
                    submit: create
                )
            }
            .padding(16)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Color.Theme.background)
        .discardGuard(isDirty: form.hasChanges && !form.isSaving) {
            if model.writerPath.last == .newNovel { model.writerPath.removeLast() }
        }
        .navigationTitle(Text("New novel"))
        .navigationBarTitleDisplayMode(.inline)
    }

    /// The request is not tied to the screen: leaving does not cancel a
    /// create the service may already have applied.
    private func create() {
        guard let service = model.manuscripts, let body = form.submit() else { return }
        Task {
            do throws(ManuscriptRequestError) {
                let novel = try await service.create(body: body)
                form.saved(novel)
                // Replace the form with the novel's page if the form is still on screen.
                if model.writerPath.last == .newNovel {
                    model.writerPath.removeLast()
                    model.writerPath.append(.novel(id: novel.id))
                }
            } catch {
                if error.error == .signedOut {
                    form.cancelled()
                } else {
                    form.failed(NovelFormFailure(error))
                }
            }
        }
    }
}
