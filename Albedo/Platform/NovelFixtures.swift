#if DEBUG
import Foundation

/// Canned novels-service answers for the Debug fixtures.
///
/// `ALBEDO_FIXTURE_CATALOG=empty|error` changes the catalog answer
/// (`ALBEDO_FIXTURE_SEARCH=<text>` starts the catalog with that search),
/// `ALBEDO_FIXTURE_NOVEL=<id>` opens a novel page (`missing` for one that is
/// not found) and `ALBEDO_FIXTURE_CHAPTER=<id>` opens the reader on it.
/// `ALBEDO_FIXTURE_LIBRARY=empty|error` changes the library answer.
enum NovelFixtures {
    struct Options {
        var catalog = ""
        var library = ""
    }

    static func answer(method: String, path: String, options: Options) -> (Int, String)? {
        let parts = path.split(separator: "/").map(String.init)
        switch (method, parts.first, parts.count) {
        case ("GET", "genres", 1):
            return (200, #"{"items":[{"slug":"fantasy","name":"Fantasy"},{"slug":"romance","name":"Romance"},"#
                + #"{"slug":"mystery","name":"Mystery"},{"slug":"historical","name":"Historical"}]}"#)
        case ("GET", "novels", 1):
            return catalog(options)
        case ("GET", "novels", 2):
            guard let novel = novels.first(where: { $0.id == parts[1] }) else { return notFound }
            return (200, novel.json(detail: true))
        case (_, "novels", 3), (_, "novels", 4):
            return novelPart(method: method, parts: parts)
        case ("GET", "library", 1):
            return library(options)
        case ("PUT", "library", 3), ("DELETE", "library", 3):
            return (method == "PUT" ? 200 : 204, "")
        default:
            return nil
        }
    }

    /// Chapters, one chapter, and progress of a novel.
    private static func novelPart(method: String, parts: [String]) -> (Int, String)? {
        let isLead = parts[1] == lead.id
        switch (method, parts[2], parts.count) {
        case ("GET", "chapters", 3):
            guard isLead else { return (200, #"{"items":[]}"#) }
            let items = chapters.enumerated().map { index, chapter in
                #"{"chapterId":"\#(chapter.id)","title":"\#(chapter.title)","number":\#(index + 1),"#
                    + #""publishedAt":"2026-12-\#(10 + index)T08:00:00+00:00","wordCount":\#(chapter.body.count / 6)}"#
            }
            return (200, #"{"items":[\#(items.joined(separator: ","))]}"#)
        case ("GET", "chapters", 4):
            guard isLead, let index = chapters.firstIndex(where: { $0.id == parts[3] }) else { return notFound }
            return (200, chapterJSON(index))
        case ("GET", "progress", 3):
            return isLead ? (200, progressJSON) : (204, "")
        case ("PUT", "progress", 3):
            return (200, "{}")
        default:
            return nil
        }
    }

    private static let progressJSON = #"{"novelId":"n1","chapterId":"c2","chapterNumber":2,"position":0,"#
        + #""updatedAt":"2026-12-19T20:00:00+00:00"}"#

    private static let notFound = (404, #"{"error":"not_found","message":"Not found."}"#)

    private static func catalog(_ options: Options) -> (Int, String) {
        switch options.catalog {
        case "empty":
            return (200, #"{"items":[],"total":0,"limit":20,"offset":0}"#)
        case "error":
            // An HTML error page from a proxy: an error, never an empty list.
            return (502, "<html><body>Bad gateway</body></html>")
        default:
            let items = novels.map { $0.json(detail: false) }.joined(separator: ",")
            return (200, #"{"items":[\#(items)],"total":\#(novels.count),"limit":20,"offset":0}"#)
        }
    }

    private static func library(_ options: Options) -> (Int, String) {
        switch options.library {
        case "empty":
            return (200, #"{"items":[]}"#)
        case "error":
            return (503, #"{"error":"unavailable","message":"The library is unavailable right now."}"#)
        default:
            // Reading with a new chapter, not started, and caught up.
            let reading = #"{"novel":\#(lead.json(detail: false)),"favoritedAt":"2026-12-01T09:00:00+00:00","#
                + #""progress":\#(progressJSON),"#
                + #""latestChapter":{"chapterId":"c3","number":3,"title":"Monsoon Road","#
                + #""publishedAt":"2026-12-20T07:30:00+00:00"},"unreadChapterCount":1}"#
            let unstarted = #"{"novel":\#(novels[1].json(detail: false)),"favoritedAt":"2026-12-05T09:00:00+00:00","#
                + #""progress":null,"latestChapter":{"chapterId":"m42","number":42,"title":"සමුගැනීම","#
                + #""publishedAt":"2026-12-12T10:00:00+00:00"},"unreadChapterCount":42}"#
            let caughtUp = #"{"novel":\#(novels[4].json(detail: false)),"favoritedAt":"2026-11-20T09:00:00+00:00","#
                + #""progress":{"novelId":"n5","chapterId":"t25","chapterNumber":25,"position":0.9,"#
                + #""updatedAt":"2026-12-20T07:00:00+00:00"},"#
                + #""latestChapter":{"chapterId":"t25","number":25,"title":"Ella Gap","#
                + #""publishedAt":"2026-12-20T06:00:00+00:00"},"unreadChapterCount":0}"#
            return (200, #"{"items":[\#(reading),\#(unstarted),\#(caughtUp)]}"#)
        }
    }

    // MARK: Data

    private struct FixtureNovel {
        let id: String
        let title: String
        let author: String
        let status: String
        let chapters: Int
        let updated: String
        let genres: [String]
        let favorites: Int
        var synopsis = ""
        var tags: [String] = []

        func json(detail: Bool) -> String {
            let genreList = genres.map { "\"\($0)\"" }.joined(separator: ",")
            let tagList = tags.map { "\"\($0)\"" }.joined(separator: ",")
            var fields = [
                #""id":"\#(id)""#, #""title":"\#(title)""#, #""authorId":"\#(author.lowercased())""#,
                #""authorName":"\#(author)""#, #""status":"published""#,
                #""synopsis":"\#(synopsis)""#, #""coverUrl":null"#, #""coverImageUrl":null"#,
                #""genres":[\#(genreList)]"#, #""tags":[\#(tagList)]"#, #""completionStatus":"\#(status)""#,
                #""publishedChapterCount":\#(chapters)"#, #""latestChapterPublishedAt":"\#(updated)""#,
                #""favoriteCount":\#(favorites)"#
            ]
            if detail {
                fields.append(#""inLibrary":\#(id == "n1")"#)
                fields.append(id == "n1"
                    ? #""progress":{"novelId":"n1","chapterId":"c2","chapterNumber":2,"position":0,"#
                        + #""updatedAt":"2026-12-19T20:00:00+00:00"}"#
                    : #""progress":null"#)
            }
            return "{\(fields.joined(separator: ","))}"
        }
    }

    private static let lead = FixtureNovel(
        id: "n1", title: "The Lotus Lantern", author: "Ana Perera", status: "ongoing", chapters: 3,
        updated: "2026-12-19T08:00:00+00:00", genres: ["fantasy", "historical"], favorites: 128,
        synopsis: #"In the hill city of Senkadagala, a lamp-maker's daughter finds a lantern that shows "#
            + #"the paths of the dead.\n\nShe has one monsoon to learn what it wants."#,
        tags: ["kandy", "magic", "family"]
    )

    private static let novels: [FixtureNovel] = [
        lead,
        FixtureNovel(id: "n2", title: "සඳ එළිය යට", author: "Nimali Fernando", status: "completed", chapters: 42,
                     updated: "2026-12-12T10:00:00+00:00", genres: ["romance"], favorites: 311),
        FixtureNovel(id: "n3", title: "The Clockmaker of Galle", author: "R. de Silva", status: "hiatus", chapters: 17,
                     updated: "2026-11-02T10:00:00+00:00", genres: ["mystery"], favorites: 54),
        FixtureNovel(id: "n4", title: "Salt and Monsoon", author: "Kavya Raj", status: "ongoing", chapters: 8,
                     updated: "2026-12-18T10:00:00+00:00", genres: ["historical"], favorites: 22),
        FixtureNovel(id: "n5", title: "Night Train to Badulla", author: "Dinesh Wijesinghe", status: "ongoing",
                     chapters: 25, updated: "2026-12-20T06:00:00+00:00", genres: ["mystery", "romance"], favorites: 97)
    ]

    private struct FixtureChapter {
        let id: String
        let title: String
        let body: String
    }

    private static let chapters: [FixtureChapter] = [
        FixtureChapter(id: "c1", title: "The Lamp-Maker's Daughter", body: paragraphs(6)),
        FixtureChapter(id: "c2", title: "A Light Under the Bo Tree", body: paragraphs(8)),
        FixtureChapter(id: "c3", title: "Monsoon Road", body: #"The rain came early that year.\n\n"#
            + #"Nila closed the shutters and set the lantern on the table. It did not flicker."#)
    ]

    private static func paragraphs(_ count: Int) -> String {
        let text = [
            "The lantern had hung in her father's workshop for as long as Nila could remember, its glass clouded "
                + "with years of smoke. Nobody bought it. Nobody even asked about it.",
            "That evening the power failed across the whole hillside, and the lantern lit itself. "
                + "A thin white flame rose without oil, without a wick, and steadied.",
            "She held her breath. Through the clouded glass she could see a path she knew: the steps down to the "
                + "lake, the old wall, the temple gate. But the people on it walked without shadows.",
            "“Put it out,” her grandmother said from the doorway. Her voice was calm, but her hands shook.",
            "Nila did not put it out. She watched until the last of the walkers had passed the gate, and only then "
                + "did the flame bow, as if it were thanking her, and go dark."
        ]
        return (0..<count).map { text[$0 % text.count] }.joined(separator: #"\n\n"#)
    }

    private static func chapterJSON(_ index: Int) -> String {
        let chapter = chapters[index]
        let previous = index > 0 ? #""\#(chapters[index - 1].id)""# : "null"
        let next = index + 1 < chapters.count ? #""\#(chapters[index + 1].id)""# : "null"
        return #"{"novelId":"n1","novelTitle":"\#(lead.title)","chapterId":"\#(chapter.id)","#
            + #""title":"\#(chapter.title)","number":\#(index + 1),"totalPublishedChapters":\#(chapters.count),"#
            + #""previousChapterId":\#(previous),"nextChapterId":\#(next),"body":"\#(chapter.body)","#
            + #""wordCount":120,"publishedAt":"2026-12-12T08:00:00+00:00"}"#
    }
}
#endif
