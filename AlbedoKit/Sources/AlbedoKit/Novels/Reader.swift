import Foundation

/// Reader rules shared with the web app's `domain/reader.ts`.
public enum Reader {
    /// Splits a plain-text chapter body into paragraphs at blank lines. Single
    /// line breaks stay inside their paragraph; the text is never parsed as HTML.
    public static func paragraphs(_ body: String?) -> [String] {
        guard let body, !body.isEmpty else { return [] }
        let lines = body
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false)
        var paragraphs: [String] = []
        var current: [Substring] = []
        func close() {
            let text = current.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { paragraphs.append(text) }
            current = []
        }
        for line in lines {
            // A line of only spaces or tabs is blank.
            if line.allSatisfy({ $0 == " " || $0 == "\t" }) {
                close()
            } else {
                current.append(line)
            }
        }
        close()
        return paragraphs
    }

    /// How far down the chapter the reader is, from 0 (top) to 1 (bottom).
    public static func scrollFraction(offset: Double, contentHeight: Double, viewportHeight: Double) -> Double {
        let range = contentHeight - viewportHeight
        guard range > 0, offset.isFinite else { return 0 }
        return min(max(offset / range, 0), 1)
    }

    /// The chapter the novel page's primary action opens: the progress chapter
    /// while it is still published, otherwise chapter 1; `nil` when nothing is
    /// published.
    public static func readingTarget(
        chapters: [PublishedChapter],
        progress: ReadingProgress?
    ) -> ReadingTarget? {
        guard let first = chapters.first else { return nil }
        if let progress, let resumed = chapters.first(where: { $0.chapterId == progress.chapterId }) {
            return ReadingTarget(chapter: resumed, resume: true)
        }
        return ReadingTarget(chapter: first, resume: false)
    }

    /// How a chapter opens given the saved progress. Opening the saved
    /// chapter restores its position and sends nothing, so opening it again
    /// never resets the saved place; only the reader's own scrolling saves.
    /// Opening another chapter saves it at the top. When the progress could
    /// not be loaded, nothing is saved on open, so an error never replaces
    /// real progress.
    public static func openingPlan(saved: SavedProgress, chapterId: String) -> OpeningPlan {
        switch saved {
        case .unknown:
            OpeningPlan(restore: nil, save: false)
        case .known(let progress?) where progress.chapterId == chapterId:
            OpeningPlan(restore: progress.position ?? 0, save: false)
        case .known:
            OpeningPlan(restore: nil, save: true)
        }
    }
}

/// The chapter the novel page's primary action opens.
public struct ReadingTarget: Equatable, Sendable {
    public let chapter: PublishedChapter
    /// True for "Continue reading", false for "Start reading".
    public let resume: Bool
}

/// What the reader knows about saved progress when a chapter opens.
public enum SavedProgress: Equatable, Sendable {
    /// The service answered: progress, or none (`204`/`404`).
    case known(ReadingProgress?)
    /// Loading the progress failed: it may exist.
    case unknown
}

public struct OpeningPlan: Equatable, Sendable {
    /// Scroll fraction to restore, or `nil` to start at the top.
    public let restore: Double?
    /// Whether opening the chapter saves progress at once (position 0).
    public let save: Bool
}

/// Where the reader is among the published chapters.
public struct ChapterNavigation: Equatable, Sendable {
    public let number: Int
    public let total: Int
    public let previousChapterId: String?
    public let nextChapterId: String?

    public init(_ content: ChapterContent) {
        number = content.number
        total = content.totalPublishedChapters
        previousChapterId = content.previousChapterId
        nextChapterId = content.nextChapterId
    }

    /// The latest published chapter: the reader shows the end message.
    public var isLatest: Bool {
        nextChapterId == nil
    }
}

/// What the reader knows about server progress while chapters open.
///
/// Server progress is read until a chapter has actually been shown. A failed
/// chapter load leaves it as it was, so "Try again" restores the saved place
/// instead of saving the chapter at the top over it. Once a chapter has been
/// shown, the reader itself has saved the newest place, and every chapter it
/// moves to starts at the top.
public struct ReaderProgressState: Equatable, Sendable {
    private var server: ReadingProgress??
    private var shownChapter = false

    public init() {}

    /// Whether `GET /novels/{id}/progress` should be read before opening a chapter.
    public var needsServerProgress: Bool {
        !shownChapter && server == nil
    }

    /// Records the answer to `GET /novels/{id}/progress` (`nil` for none).
    public mutating func received(_ progress: ReadingProgress?) {
        server = .some(progress)
    }

    /// How `chapterId` opens. Before any chapter is shown this follows the
    /// server progress (or saves nothing when it could not be read).
    public func plan(for chapterId: String) -> OpeningPlan {
        if shownChapter {
            return Reader.openingPlan(saved: .known(nil), chapterId: chapterId)
        }
        guard let server else {
            return Reader.openingPlan(saved: .unknown, chapterId: chapterId)
        }
        return Reader.openingPlan(saved: .known(server), chapterId: chapterId)
    }

    /// A chapter is on screen at its starting place.
    public mutating func chapterShown() {
        shownChapter = true
    }
}

extension ReaderSettings {
    /// Extra space between lines so that a line is `lineHeight` times the text
    /// size, as the web's CSS `line-height`. `naturalLineHeight` is the line
    /// height the font already has at that size.
    public func lineSpacing(fontSize: Double, naturalLineHeight: Double) -> Double {
        max(fontSize * lineSpacing.lineHeight - naturalLineHeight, 0)
    }

    /// The body size for the reader's Dynamic Type setting: the chosen size
    /// grows or shrinks by the same factor as the system body text
    /// (`scaledBody` over its default of 17 points).
    public func scaledFontSize(scaledBody: Double) -> Double {
        guard scaledBody.isFinite, scaledBody > 0 else { return Double(fontSize) }
        return Double(fontSize) * scaledBody / 17
    }
}

extension Novel {
    /// The novel after a library change that the service accepted, for when
    /// reading it back fails: `inLibrary` and the library count follow.
    public func updatingLibrary(_ inLibrary: Bool) -> Novel {
        guard inLibrary != self.inLibrary else { return self }
        return Novel(
            id: id, title: title, authorId: authorId, authorName: authorName, synopsis: synopsis,
            coverUrl: coverUrl, coverImageUrl: coverImageUrl, genres: genres, tags: tags,
            completionStatus: completionStatus, publishedChapterCount: publishedChapterCount,
            latestChapterPublishedAt: latestChapterPublishedAt,
            favoriteCount: max(favoriteCount + (inLibrary ? 1 : -1), 0),
            inLibrary: inLibrary, progress: progress
        )
    }
}
