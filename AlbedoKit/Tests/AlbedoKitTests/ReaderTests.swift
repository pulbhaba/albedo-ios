@testable import AlbedoKit
import Foundation
import Testing

struct ParagraphTests {
    @Test func splitsAtBlankLines() {
        #expect(Reader.paragraphs("One.\n\nTwo.\n \t\n\nThree.") == ["One.", "Two.", "Three."])
    }

    @Test func keepsSingleLineBreaks() {
        #expect(Reader.paragraphs("A poem\nline two\n\nNext") == ["A poem\nline two", "Next"])
    }

    @Test func normalisesLineEndingsAndTrims() {
        #expect(Reader.paragraphs("\r\n  One.\r\n\r\nTwo.\rmore\r\r") == ["One.", "Two.\nmore"])
    }

    @Test func neverParsesMarkup() {
        #expect(Reader.paragraphs("<b>bold</b>\n\n&amp;") == ["<b>bold</b>", "&amp;"])
    }

    @Test func handlesEmptyBodies() {
        #expect(Reader.paragraphs(nil).isEmpty)
        #expect(Reader.paragraphs("").isEmpty)
        #expect(Reader.paragraphs("\n\n  \n").isEmpty)
    }

    @Test func keepsSinhalaText() {
        #expect(Reader.paragraphs("සිත්තරා\n\nකතාව") == ["සිත්තරා", "කතාව"])
    }
}

struct ReadingPositionTests {
    private let chapters = [
        PublishedChapter(chapterId: "c1", title: "One", number: 1),
        PublishedChapter(chapterId: "c2", title: "Two", number: 2)
    ]

    private func progress(_ chapterId: String, _ position: Double? = 0.4) -> ReadingProgress {
        ReadingProgress(novelId: "n1", chapterId: chapterId, chapterNumber: 2, position: position)
    }

    @Test func startsOrContinues() {
        #expect(Reader.readingTarget(chapters: chapters, progress: nil)
            == ReadingTarget(chapter: chapters[0], resume: false))
        #expect(Reader.readingTarget(chapters: chapters, progress: progress("c2"))
            == ReadingTarget(chapter: chapters[1], resume: true))
        // The progress chapter was unpublished: start again.
        #expect(Reader.readingTarget(chapters: chapters, progress: progress("gone"))?.resume == false)
        #expect(Reader.readingTarget(chapters: [], progress: progress("c2")) == nil)
    }

    @Test func restoresTheSavedChapterWithoutSaving() {
        #expect(Reader.openingPlan(saved: .known(progress("c2")), chapterId: "c2")
            == OpeningPlan(restore: 0.4, save: false))
        #expect(Reader.openingPlan(saved: .known(progress("c2", nil)), chapterId: "c2")
            == OpeningPlan(restore: 0, save: false))
    }

    @Test func savesAnotherChapterAtTheTop() {
        #expect(Reader.openingPlan(saved: .known(progress("c1")), chapterId: "c2")
            == OpeningPlan(restore: nil, save: true))
        #expect(Reader.openingPlan(saved: .known(nil), chapterId: "c2") == OpeningPlan(restore: nil, save: true))
    }

    @Test func savesNothingWhenProgressIsUnknown() {
        #expect(Reader.openingPlan(saved: .unknown, chapterId: "c2") == OpeningPlan(restore: nil, save: false))
    }

    @Test func measuresTheScrollFraction() {
        #expect(Reader.scrollFraction(offset: 500, contentHeight: 1200, viewportHeight: 200) == 0.5)
        #expect(Reader.scrollFraction(offset: -40, contentHeight: 1200, viewportHeight: 200) == 0)
        #expect(Reader.scrollFraction(offset: 5000, contentHeight: 1200, viewportHeight: 200) == 1)
        #expect(Reader.scrollFraction(offset: 10, contentHeight: 100, viewportHeight: 200) == 0)
        #expect(Reader.scrollFraction(offset: .nan, contentHeight: 1200, viewportHeight: 200) == 0)
    }
}

struct ReaderSettingsTests {
    @Test func readsStoredSettings() {
        let stored = ReaderSettings(fontSize: 24, fontFamily: .sans, lineSpacing: .relaxed, theme: .sepia)
        #expect(ReaderSettings.load(from: stored.encoded()) == stored)
    }

    @Test func fallsBackForInvalidValues() {
        let data = Data(#"{"fontSize":99,"fontFamily":"comic","theme":"light"}"#.utf8)
        #expect(ReaderSettings.load(from: data) == ReaderSettings(theme: .light))
        #expect(ReaderSettings.load(from: Data("nope".utf8)) == .standard)
        #expect(ReaderSettings.load(from: nil) == .standard)
    }

    @Test func stepsTheFontSize() {
        #expect(ReaderSettings().steppingFontSize(1).fontSize == 22)
        #expect(ReaderSettings(fontSize: 16).steppingFontSize(-1).fontSize == 16)
        #expect(ReaderSettings(fontSize: 26).steppingFontSize(1).fontSize == 26)
        #expect(!ReaderSettings(fontSize: 26).canIncreaseFontSize)
        #expect(!ReaderSettings(fontSize: 16).canDecreaseFontSize)
    }

    @Test func hasThePalettes() {
        #expect(ReaderPalette.of(.dark).background.hex == "#1A1A1C")
        #expect(ReaderPalette.of(.dark).isDark)
        #expect(!ReaderPalette.of(.sepia).isDark)
        #expect(ReaderPalette.of(.light).text.hex == "#1F2328")
    }
}

struct CoverTests {
    private let base = URL(string: "http://localhost:8000")!

    @Test func prefersTheUploadedCover() {
        let source = Covers.source(
            coverImageUrl: "/covers/n1/abc_D-9.webp", coverUrl: "https://example.com/c.png", novelsBaseURL: base
        )
        #expect(source == .image(URL(string: "http://localhost:8000/covers/n1/abc_D-9.webp")!))
    }

    @Test func keepsTheBasePath() {
        let source = Covers.source(
            coverImageUrl: "/covers/n1/a.jpg",
            coverUrl: nil,
            novelsBaseURL: URL(string: "https://api.example.com/novels/")!
        )
        #expect(source == .image(URL(string: "https://api.example.com/novels/covers/n1/a.jpg")!))
    }

    @Test(arguments: [
        "/covers/n1/a.gif", "/covers/../a.png", "covers/n1/a.png", "/covers/n1/x/a.png",
        "https://evil.example/covers/n/a.png",
        "/covers/n1/a.png?x=1", "/covers//a.png"
    ])
    func ignoresOtherUploadedPaths(path: String) {
        #expect(Covers.source(coverImageUrl: path, coverUrl: nil, novelsBaseURL: base) == .generated)
    }

    @Test func usesOnlyWebCoverURLs() {
        #expect(Covers.source(coverImageUrl: nil, coverUrl: " https://example.com/c.png ", novelsBaseURL: base)
            == .image(URL(string: "https://example.com/c.png")!))
        let unsafe = [
            "javascript:alert(1)", "file:///etc/passwd", "ftp://example.com/c.png", "/relative.png", "", "http://"
        ]
        for url in unsafe {
            #expect(Covers.source(coverImageUrl: nil, coverUrl: url, novelsBaseURL: base) == .generated)
        }
    }

    @Test func generatesInitials() {
        #expect(GeneratedCover(id: "1", title: "the river road").initials == "TR")
        #expect(GeneratedCover(id: "1", title: "“Moon” — and stars").initials == "MA")
        #expect(GeneratedCover(id: "1", title: "සිත්තරා කතා").initials == "සි" + "ක")
        #expect(GeneratedCover(id: "1", title: "— !").initials == "?")
    }

    @Test func matchesTheWebHue() {
        // `hashString("1:A")` in the web app: ((49*31+58)*31+65) = 48952, 48952 % 360 = 352.
        #expect(GeneratedCover.hash("1:A") == 48952)
        #expect(GeneratedCover(id: "1", title: "A").hue == 352)
        #expect(GeneratedCover(id: "1", title: "A").secondHue == 32)
        // Long titles wrap to 32 bits like `| 0` in JavaScript and stay non-negative.
        #expect(GeneratedCover(id: "n", title: String(repeating: "z", count: 200)).hue >= 0)
    }
}

struct ServiceTimeTests {
    @Test func parsesServiceTimestamps() {
        let expected = Date(timeIntervalSince1970: 1_766_224_800)
        #expect(ServiceTime.parse("2025-12-20T10:00:00+00:00") == expected)
        #expect(ServiceTime.parse("2025-12-20T10:00:00Z") == expected)
        #expect(ServiceTime.parse("2025-12-20T10:00:00") == expected)
        let fractional = ServiceTime.parse("2025-12-20T10:00:00.250000+00:00")
        #expect(fractional.map { abs($0.timeIntervalSince(expected) - 0.25) < 0.001 } == true)
        #expect(ServiceTime.parse("yesterday") == nil)
        #expect(ServiceTime.parse(nil) == nil)
    }

    @Test func namesGenres() {
        let genres = [Genre(slug: "sci-fi", name: "Science fiction")]
        #expect(Genre.name(for: "sci-fi", in: genres) == "Science fiction")
        #expect(Genre.name(for: "slice-of-life", in: genres) == "Slice of life")
    }
}
