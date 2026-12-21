import AlbedoKit
import SwiftUI
import UIKit

/// A screen pushed on the My novels tab.
enum WriterRoute: Hashable {
    case newNovel
    case novel(id: String)
    case chapter(novelId: String, chapterId: String)
}

extension View {
    /// The writer's screens, pushed on the My novels tab.
    func writerDestinations(model: AppModel) -> some View {
        navigationDestination(for: WriterRoute.self) { route in
            switch route {
            case .newNovel:
                NewNovelView(model: model)
            case .novel(let id):
                NovelDashboardView(model: model, novelId: id)
            case .chapter(let novelId, let chapterId):
                ChapterEditorView(model: model, novelId: novelId, chapterId: chapterId)
            }
        }
    }
}

extension ChapterState {
    var label: String {
        switch self {
        case .draft: String(localized: "Draft")
        case .published: String(localized: "Published")
        case .changesNotPublished: String(localized: "Changes not published")
        }
    }

    var color: Color {
        switch self {
        case .draft: Color.Theme.textSecondary
        case .published: Color.Theme.success
        case .changesNotPublished: Color.Theme.warning
        }
    }
}

extension PublishAction {
    var label: String {
        switch self {
        case .publish: String(localized: "Publish")
        case .publishChanges: String(localized: "Publish changes")
        }
    }

    var action: ChapterAction {
        switch self {
        case .publish: .publish
        case .publishChanges: .publishChanges
        }
    }
}

extension Manuscript {
    var statusLabel: String {
        isPublished ? String(localized: "Published") : String(localized: "Draft")
    }
}

enum WriterFormat {
    /// "3 published chapters · 1 draft".
    static func counts(published: Int, drafts: Int) -> String {
        let chapters = String(localized: "\(published) published chapters", locale: .app)
        return chapters + " · " + String(localized: "\(drafts) drafts", locale: .app)
    }

    static func words(_ count: Int) -> String {
        String(localized: "\(count) words", locale: .app)
    }

    /// A date and time in the user's locale, or `nil` without a valid time.
    static func dateTime(_ value: String?) -> String? {
        ServiceTime.parse(value).map { style($0, date: .abbreviated, time: .shortened) }
    }

    static func date(_ value: String?) -> String? {
        ServiceTime.parse(value).map { style($0, date: .abbreviated, time: .omitted) }
    }

    /// A date in the app's language (not the device's, when the app does not have it).
    static func style(_ date: Date, date dateStyle: Date.FormatStyle.DateStyle,
                      time: Date.FormatStyle.TimeStyle) -> String {
        date.formatted(Date.FormatStyle(date: dateStyle, time: time, locale: .app))
    }

    /// "120 words · Updated 2 hours ago · Published 3 Dec 2026".
    static func chapterLine(_ chapter: ManuscriptChapter) -> String {
        var parts = [words(chapter.wordCount)]
        if let updated = NovelFormat.updated(chapter.updatedAt) { parts.append(updated) }
        if let published = date(chapter.publishedAt) {
            parts.append(String(localized: "Published \(published)", locale: .app))
        }
        return parts.joined(separator: " · ")
    }
}

extension ContentError {
    /// The message for a writer screen: `403` and `404` speak about the writer's own novels.
    var writerMessage: String {
        switch self {
        case .forbidden: String(localized: "Your account does not have writer access.")
        case .notFound: String(localized: "This novel could not be found. It may have been deleted.")
        default: message
        }
    }
}

// MARK: Leaving with unsaved changes

/// While a form has unsaved changes, Back asks before discarding them (the
/// swipe back is off then, as the system back button is replaced).
struct DiscardGuard: ViewModifier {
    let isDirty: Bool
    let leave: () -> Void
    @State private var asks = false

    func body(content: Content) -> some View {
        content
            .navigationBarBackButtonHidden(isDirty)
            .toolbar {
                if isDirty {
                    ToolbarItem(placement: .topBarLeading) {
                        Button { asks = true } label: {
                            Image(systemName: "chevron.left")
                        }
                        .accessibilityLabel(Text("Back"))
                        .accessibilityIdentifier("writer.back")
                    }
                }
            }
            .alert(Text("Discard unsaved changes?"), isPresented: $asks) {
                Button("Discard", role: .destructive, action: leave)
                Button("Keep editing", role: .cancel) {}
            } message: {
                Text("Your changes to the novel details have not been saved.")
            }
    }
}

extension View {
    func discardGuard(isDirty: Bool, leave: @escaping () -> Void) -> some View {
        modifier(DiscardGuard(isDirty: isDirty, leave: leave))
    }
}

// MARK: Takedown

/// Shown to the author while an administrator has taken the novel down.
struct TakedownNoticeView: View {
    let moderation: Moderation

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("An administrator took this novel down")
                .font(.app(.subheadline, weight: .semibold))
                .foregroundStyle(Color.Theme.error)
            Text("""
                Readers cannot open it right now. You can keep editing, but publishing is disabled \
                until an administrator restores it.
                """)
                .font(.app(.subheadline))
                .foregroundStyle(Color.Theme.textPrimary)
            if !moderation.reason.isEmpty {
                Text("Reason")
                    .font(.app(.subheadline, weight: .semibold))
                    .foregroundStyle(Color.Theme.textPrimary)
                Text(verbatim: moderation.reason)
                    .font(.app(.subheadline))
                    .foregroundStyle(Color.Theme.textPrimary)
            }
            if let time = WriterFormat.dateTime(moderation.takenDownAt) {
                Text(verbatim: String(localized: "Taken down \(time)", locale: .app))
                    .font(.app(.caption))
                    .foregroundStyle(Color.Theme.textSecondary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color.Theme.error.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.Theme.error.opacity(0.5), lineWidth: 1))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("writer.takedown")
    }
}

// MARK: Covers

/// Owner cover bytes already loaded, by novel and cover path, so lists do
/// not fetch the same image again.
@MainActor
enum OwnerCoverCache {
    private static var images: [String: UIImage] = [:]

    static func image(for key: String) -> UIImage? {
        images[key]
    }

    static func store(_ image: UIImage, for key: String) {
        if images.count > 100 { images.removeAll() }
        images[key] = image
    }

    /// Forgets every image (the session ended or another account signed in).
    static func removeAll() {
        images.removeAll()
    }
}

/// A novel's cover as its author sees it: the public or external image
/// (loaded without a token), the uploaded cover through the bearer route
/// while readers cannot see it, else the generated cover.
struct ManuscriptCoverView: View {
    let novel: Manuscript
    let model: AppModel

    @State private var ownerImage: UIImage?
    @State private var ownerFailed = false

    private var source: ManuscriptCoverSource {
        guard let base = model.configuration?.novelsBaseURL else { return .generated }
        return ManuscriptCoverSource(novel, novelsBaseURL: base)
    }

    var body: some View {
        let generated = GeneratedCover(id: novel.id, title: novel.title)
        Color.Theme.raisedSurface
            .aspectRatio(2.0 / 3.0, contentMode: .fit)
            .overlay {
                switch source {
                case .image(let url):
                    AsyncImage(url: url) { phase in
                        switch phase {
                        case .success(let image): image.resizable().scaledToFill()
                        case .failure: GeneratedCoverView(cover: generated)
                        default: Color.Theme.raisedSurface
                        }
                    }
                case .owner(let novelId, let path):
                    ownerCover(key: "\(novelId)\(path)", novelId: novelId, generated: generated)
                case .generated:
                    GeneratedCoverView(cover: generated)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.Theme.border, lineWidth: 1))
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private func ownerCover(key: String, novelId: String, generated: GeneratedCover) -> some View {
        Group {
            if let image = ownerImage ?? OwnerCoverCache.image(for: key) {
                Image(uiImage: image).resizable().scaledToFill()
            } else if ownerFailed {
                GeneratedCoverView(cover: generated)
            } else {
                Color.Theme.raisedSurface
            }
        }
        .task(id: key) {
            guard OwnerCoverCache.image(for: key) == nil, let service = model.manuscripts else { return }
            do {
                guard let data = try await service.ownerCover(novelId: novelId),
                      let image = UIImage(data: data)
                else {
                    ownerFailed = true
                    return
                }
                OwnerCoverCache.store(image, for: key)
                ownerImage = image
            } catch {
                // A cancelled load (the row scrolled away) tries again next time.
                if !Task.isCancelled { ownerFailed = true }
            }
        }
    }
}
