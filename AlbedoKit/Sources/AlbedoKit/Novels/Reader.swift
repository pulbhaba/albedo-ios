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
