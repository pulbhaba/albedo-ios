#if DEBUG
import Foundation

/// Canned writer answers (`/manuscripts/...`) for the Debug fixtures.
///
/// `ALBEDO_FIXTURE_WRITER=empty|error` changes the My novels answer;
/// `ALBEDO_FIXTURE_MANUSCRIPT=<id>` opens a novel's page (`w1` published with a
/// draft and pending changes, `w2` a draft without chapters, `w3` taken down),
/// `ALBEDO_FIXTURE_MANUSCRIPT=new` opens New novel, and
/// `ALBEDO_FIXTURE_SECTION=settings` opens the page's settings.
enum WriterFixtures {
    static func answer(method: String, path: String, option: String) -> (Int, String)? {
        let parts = path.split(separator: "/").map(String.init)
        guard parts.first == "manuscripts" else { return nil }
        switch (method, parts.count) {
        case ("GET", 1):
            return list(option)
        case ("POST", 1):
            return (201, novels[1].json)
        case (_, 2):
            guard let novel = novels.first(where: { $0.id == parts[1] }) else { return notFound }
            return method == "DELETE" ? (204, "") : (200, novel.json)
        case (_, 3), (_, 4), (_, 5):
            return novelPart(method: method, parts: parts)
        default:
            return nil
        }
    }

    /// The cover, the chapter list, New chapter and the order of a novel.
    private static func novelPart(method: String, parts: [String]) -> (Int, String)? {
        let list = #"{"items":[\#(chapters(of: parts[1]).map(\.json).joined(separator: ","))]}"#
        switch (method, parts[2], parts.count) {
        case ("GET", "cover", 3):
            return notFound
        case ("GET", "chapters", 3):
            return (200, list)
        case ("POST", "chapters", 3):
            return (201, FixtureChapter(id: "new", title: "Untitled chapter", order: 4, status: "draft").json)
        case ("PUT", "chapters", 4) where parts[3] == "order":
            return (200, list)
        case (_, "chapters", 4), (_, "chapters", 5):
            return chapterAnswer(method: method, parts: parts)
        default:
            return nil
        }
    }

    private static func chapterAnswer(method: String, parts: [String]) -> (Int, String)? {
        guard let chapter = chapters(of: parts[1]).first(where: { $0.id == parts[3] }) else { return notFound }
        switch (method, parts.count == 5 ? parts[4] : "") {
        case ("DELETE", ""):
            return (204, "")
        case ("GET", ""), ("PUT", ""):
            return (200, chapter.draftJSON)
        case ("POST", "publish"):
            if parts[1] == "w3" {
                return (409, #"{"error":"conflict","message":"This novel was taken down."}"#)
            }
            var published = chapter
            published.status = "published"
            published.changes = false
            return (200, published.json)
        case ("POST", "unpublish"):
            var draft = chapter
            draft.status = "draft"
            return (200, draft.json)
        default:
            return (200, chapter.json)
        }
    }

    private static let notFound = (404, #"{"error":"not_found","message":"Not found."}"#)

    private static func list(_ option: String) -> (Int, String) {
        switch option {
        case "empty":
            return (200, #"{"items":[],"total":0,"limit":100,"offset":0}"#)
        case "error":
            return (503, #"{"error":"unavailable","message":"The novels service is unavailable right now."}"#)
        default:
            let items = novels.map(\.json).joined(separator: ",")
            return (200, #"{"items":[\#(items)],"total":\#(novels.count),"limit":100,"offset":0}"#)
        }
    }

    // MARK: Data

    private struct FixtureNovel {
        let id: String
        let title: String
        let status: String
        let completion: String
        let published: Int
        let drafts: Int
        let updated: String
        var synopsis = ""
        var genres: [String] = []
        var tags: [String] = []
        var moderation = "null"

        var json: String {
            let genreList = genres.map { "\"\($0)\"" }.joined(separator: ",")
            let tagList = tags.map { "\"\($0)\"" }.joined(separator: ",")
            return #"{"id":"\#(id)","title":"\#(title)","authorId":"ana","authorName":"Ana Perera","#
                + #""status":"\#(status)","synopsis":"\#(synopsis)","coverUrl":null,"coverImageUrl":null,"#
                + #""genres":[\#(genreList)],"tags":[\#(tagList)],"completionStatus":"\#(completion)","isbn":null,"#
                + #""publishedChapterCount":\#(published),"chapterCount":\#(published + drafts),"#
                + #""draftChapterCount":\#(drafts),"favoriteCount":12,"createdAt":"2026-11-01T09:00:00+00:00","#
                + #""updatedAt":"\#(updated)","moderation":\#(moderation)}"#
        }
    }

    /// A chapter's working draft text.
    static let draftBody = "The rain came early that year.\\n\\nNila closed the shutters and set the lantern "
        + "on the table. It did not flicker. Outside, the lake had swallowed the last of the light, and the "
        + "temple drums began, slow and patient, the way they did before a storm."

    private struct FixtureChapter {
        let id: String
        let title: String
        let order: Int
        var status: String
        var changes = false
        var words = 1240

        var draftJSON: String {
            String(json.dropLast()) + #","body":"\#(WriterFixtures.draftBody)","version":2}"#
        }

        var json: String {
            let published = status == "published" ? #""2026-12-1\#(order)T08:00:00+00:00""# : "null"
            return #"{"novelId":"w1","chapterId":"\#(id)","title":"\#(title)","displayOrder":\#(order),"#
                + #""status":"\#(status)","hasUnpublishedChanges":\#(changes),"wordCount":\#(words),"#
                + #""publishedVersion":\#(status == "published" ? "1" : "null"),"latestVersion":1,"#
                + #""createdAt":"2026-12-01T08:00:00+00:00","updatedAt":"2026-12-19T1\#(order):00:00+00:00","#
                + #""publishedAt":\#(published),"lastPublishedAt":\#(published)}"#
        }
    }

    private static let novels: [FixtureNovel] = [
        FixtureNovel(
            id: "w1", title: "The Lotus Lantern", status: "published", completion: "ongoing", published: 2,
            drafts: 1, updated: "2026-12-19T13:00:00+00:00",
            synopsis: "In the hill city of Senkadagala, a lamp-maker's daughter finds a lantern that shows "
                + "the paths of the dead.",
            genres: ["fantasy", "historical"], tags: ["kandy", "magic"]
        ),
        FixtureNovel(id: "w2", title: "සඳ එළිය යට", status: "draft", completion: "ongoing", published: 0, drafts: 0,
                     updated: "2026-12-18T10:00:00+00:00"),
        FixtureNovel(
            id: "w3", title: "Salt and Monsoon", status: "published", completion: "hiatus", published: 1, drafts: 1,
            updated: "2026-12-10T10:00:00+00:00",
            moderation: #"{"state":"taken_down","reason":"The first chapter copies text from another author.","#
                + #""at":"2026-12-15T09:30:00+00:00","by":"admin"}"#
        )
    ]

    private static func chapters(of novelId: String) -> [FixtureChapter] {
        switch novelId {
        case "w1":
            [FixtureChapter(id: "c1", title: "The Lamp-Maker's Daughter", order: 1, status: "published"),
             FixtureChapter(id: "c2", title: "A Light Under the Bo Tree", order: 2, status: "published",
                            changes: true, words: 1810),
             FixtureChapter(id: "c3", title: "Monsoon Road", order: 3, status: "draft", words: 420)]
        case "w3":
            [FixtureChapter(id: "s1", title: "Harbour Lights", order: 1, status: "published"),
             FixtureChapter(id: "s2", title: "The Salt Pans", order: 2, status: "draft", words: 300)]
        default:
            []
        }
    }
}
#endif
