#if DEBUG
import AlbedoKit
import Foundation

/// Canned moderation and genre answers (`/moderation/...`) for the Debug fixtures.
///
/// Novels: `m1` published with three chapters, `m2` taken down, `m3`
/// restored. `ALBEDO_FIXTURE_ADMIN_LIST=empty|error` changes the lists. On a
/// novel, `ALBEDO_FIXTURE_MODERATION=takedown|restore` opens that dialog (a
/// takedown with a reason); on Genres, `ALBEDO_FIXTURE_GENRE=retire:<slug>`
/// asks to retire that genre. Adding the slug `fantasy` answers `409`.
enum ModerationFixtures {
    static func answer(_ request: URLRequest, option: String) -> (Int, String)? {
        let parts = (request.url?.path ?? "").split(separator: "/").map(String.init)
        let method = request.httpMethod ?? "GET"
        guard parts.first == "moderation", parts.count >= 2 else { return nil }
        if option == "error", method == "GET", parts.count == 2 {
            return (503, #"{"error":"unavailable","message":"The novels service is unavailable right now."}"#)
        }
        switch parts[1] {
        case "novels": return novels(method: method, parts: parts, request: request, option: option)
        case "genres": return genres(method: method, parts: parts, request: request, option: option)
        default: return nil
        }
    }

    private static let notFound = (404, #"{"error":"not_found","message":"Not found."}"#)

    // MARK: Novels

    private static func novels(method: String, parts: [String], request: URLRequest, option: String) -> (Int, String) {
        if parts.count == 2 {
            let list = option == "empty" ? [] : fixtureNovels
            let items = list.map { $0.json(chapters: false) }.joined(separator: ",")
            return (200, #"{"items":[\#(items)],"total":\#(list.count),"limit":20,"offset":0}"#)
        }
        guard var novel = fixtureNovels.first(where: { $0.id == parts[2] }) else { return notFound }
        switch (method, parts.count) {
        case ("GET", 3):
            return (200, novel.json(chapters: true))
        case ("GET", 5):
            return chapter(novel, chapterId: parts[4])
        case ("POST", 4) where parts[3] == "takedown":
            let body = try? JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: String]
            novel.state = "taken_down"
            novel.reason = body?["reason"]
            novel.actedBy = "ana"
            return (200, novel.json(chapters: false))
        case ("POST", 4) where parts[3] == "restore":
            novel.state = "published"
            novel.reason = nil
            novel.actedBy = "ana"
            return (200, novel.json(chapters: false))
        default:
            return notFound
        }
    }

    private static func chapter(_ novel: FixtureNovel, chapterId: String) -> (Int, String) {
        guard let index = chapterTitles.firstIndex(where: { $0.0 == chapterId }) else { return notFound }
        let previous = index > 0 ? #""\#(chapterTitles[index - 1].0)""# : "null"
        let next = index + 1 < chapterTitles.count ? #""\#(chapterTitles[index + 1].0)""# : "null"
        return (200, #"{"novelId":"\#(novel.id)","novelTitle":"\#(novel.title)","chapterId":"\#(chapterId)","#
            + #""title":"\#(chapterTitles[index].1)","displayOrder":\#(index + 1),"number":\#(index + 1),"#
            + #""totalPublishedChapters":\#(chapterTitles.count),"previousChapterId":\#(previous),"#
            + #""nextChapterId":\#(next),"version":1,"publishedAt":"2026-12-0\#(index + 1)T09:00:00+00:00","#
            + #""lastPublishedAt":null,"wordCount":64,"body":"\#(WriterFixtures.draftBody)"}"#)
    }

    private static let chapterTitles = [
        ("mc1", "The Lantern"), ("mc2", "A Light Under the Bo Tree"), ("mc3", "Salt Roads")
    ]

    private struct FixtureNovel {
        let id: String
        let title: String
        let author: String
        var state: String
        var reason: String?
        var actedBy: String?
        var actedAt: String?
        let favorites: Int

        func json(chapters: Bool) -> String {
            func text(_ value: String?) -> String { value.map { "\"\($0)\"" } ?? "null" }
            let list = chapterTitles.enumerated().map { index, chapter in
                #"{"number":\#(index + 1),"chapterId":"\#(chapter.0)","title":"\#(chapter.1)","#
                    + #""publishedAt":"2026-12-0\#(index + 1)T09:00:00+00:00","lastPublishedAt":null}"#
            }
            let chapterList = chapters ? #","chapters":[\#(list.joined(separator: ","))]"# : ""
            return #"{"id":"\#(id)","title":"\#(title)","authorId":"1004\#(id.suffix(1))","#
                + #""authorName":"\#(author)","status":"published","synopsis":"A lamplighter keeps a promise.","#
                + #""coverUrl":null,"coverImageUrl":null,"genres":["fantasy","mystery"],"tags":["lanterns"],"#
                + #""completionStatus":"ongoing","publishedChapterCount":3,"#
                + #""latestChapterPublishedAt":"2026-12-03T09:00:00+00:00","favoriteCount":\#(favorites),"#
                + #""isbn":null,"createdAt":"2026-11-01T09:00:00+00:00","updatedAt":"2026-12-19T10:00:00+00:00","#
                + #""moderation":{"state":"\#(state)","reason":\#(text(reason)),"at":\#(text(actedAt)),"#
                + #""by":\#(text(actedBy))}\#(chapterList)}"#
        }
    }

    private static let fixtureNovels = [
        FixtureNovel(id: "m1", title: "The River Road", author: "Night Owl", state: "published", favorites: 12),
        FixtureNovel(id: "m2", title: "Salt and Lanterns", author: "Lake Writer", state: "taken_down",
                     reason: "Copied from another author's work.", actedBy: "dilini",
                     actedAt: "2026-12-18T15:30:00+00:00", favorites: 4),
        FixtureNovel(id: "m3", title: "Monsoon Letters", author: "S. W.", state: "published",
                     actedBy: "ana", actedAt: "2026-12-10T08:00:00+00:00", favorites: 27)
    ]

    // MARK: Genres

    private static func genres(method: String, parts: [String], request: URLRequest, option: String) -> (Int, String) {
        let body = (try? JSONSerialization.jsonObject(with: request.httpBody ?? Data())) as? [String: Any] ?? [:]
        switch (method, parts.count) {
        case ("GET", 2):
            let list = option == "empty" ? [] : fixtureGenres
            return (200, #"{"items":[\#(list.map(\.json).joined(separator: ","))]}"#)
        case ("POST", 2):
            let slug = body["slug"] as? String ?? ""
            if fixtureGenres.contains(where: { $0.slug == slug }) {
                return (409, #"{"error":"conflict","message":"A genre with this slug already exists."}"#)
            }
            return (201, FixtureGenre(slug: slug, name: body["name"] as? String ?? "", retired: false, novels: 0).json)
        case ("PATCH", 3):
            guard var genre = fixtureGenres.first(where: { $0.slug == parts[2] }) else { return notFound }
            if let name = body["name"] as? String { genre.name = name }
            if let retired = body["retired"] as? Bool { genre.retired = retired }
            return (200, genre.json)
        default:
            return notFound
        }
    }

    private struct FixtureGenre {
        let slug: String
        var name: String
        var retired: Bool
        let novels: Int

        var json: String {
            #"{"slug":"\#(slug)","name":"\#(name)","retired":\#(retired),"novelCount":\#(novels)}"#
        }
    }

    private static let fixtureGenres = [
        FixtureGenre(slug: "fantasy", name: "Fantasy", retired: false, novels: 12),
        FixtureGenre(slug: "romance", name: "Romance", retired: false, novels: 8),
        FixtureGenre(slug: "mystery", name: "Mystery", retired: false, novels: 5),
        FixtureGenre(slug: "science-fiction", name: "Science Fiction", retired: false, novels: 3),
        FixtureGenre(slug: "horror", name: "Horror", retired: true, novels: 2),
        FixtureGenre(slug: "poetry", name: "Poetry", retired: false, novels: 0)
    ]
}

extension AdminNovelModel {
    /// `ALBEDO_FIXTURE_MODERATION=takedown|restore`, once the novel shows.
    func applyFixture() {
        guard state.novel != nil, appliedFixtures.insert("moderation").inserted,
              let option = ProcessInfo.processInfo.environment["ALBEDO_FIXTURE_MODERATION"]
        else { return }
        if option == "restore" {
            openRestore()
        } else {
            openTakedown()
            editReason("Copied from another author's work without permission.")
        }
    }
}

extension AdminGenresModel {
    /// `ALBEDO_FIXTURE_GENRE=retire:<slug>`, once the list shows.
    func applyFixture() {
        guard !state.items.isEmpty, appliedFixtures.insert("genre").inserted,
              let option = ProcessInfo.processInfo.environment["ALBEDO_FIXTURE_GENRE"],
              option.hasPrefix("retire:")
        else { return }
        setRetired(String(option.dropFirst(7)), retired: true)
    }
}
#endif
