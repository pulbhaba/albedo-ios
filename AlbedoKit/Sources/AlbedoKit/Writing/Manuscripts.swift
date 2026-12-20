import Foundation

/// An administrator's action on a novel, shown to its author.
public struct Moderation: Decodable, Equatable, Sendable {
    /// `taken_down` while the novel is hidden from readers.
    public let state: String
    /// Why, in the administrator's words; empty when none was given.
    public let reason: String
    /// When it happened (`at`).
    public let takenDownAt: String?

    public init(state: String, reason: String = "", takenDownAt: String? = nil) {
        self.state = state
        self.reason = reason
        self.takenDownAt = takenDownAt
    }

    enum CodingKeys: String, CodingKey {
        case state, reason
        case takenDownAt = "at"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        state = try container.decode(String.self, forKey: .state)
        reason = ((try? container.decodeIfPresent(String.self, forKey: .reason)) ?? nil)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        takenDownAt = try? container.decodeIfPresent(String.self, forKey: .takenDownAt)
    }

    public var isTakenDown: Bool {
        state == "taken_down"
    }
}

/// A novel as its author sees it (`/manuscripts`): the reader fields plus
/// the draft and chapter counts, the ISBN and any takedown.
///
/// `id` and `title` are required; other fields fall back to empty values.
public struct Manuscript: Decodable, Equatable, Identifiable, Sendable {
    public let id: String
    public let title: String
    /// Published once a chapter is published; not set directly.
    public let isPublished: Bool
    public let synopsis: String
    public let coverUrl: String?
    public let coverImageUrl: String?
    public let genres: [String]
    public let tags: [String]
    public let completionStatus: CompletionStatus?
    public let isbn: String?
    public let publishedChapterCount: Int
    public let draftChapterCount: Int
    public let updatedAt: String?
    public let moderation: Moderation?

    public init(
        id: String,
        title: String,
        isPublished: Bool = false,
        synopsis: String = "",
        coverUrl: String? = nil,
        coverImageUrl: String? = nil,
        genres: [String] = [],
        tags: [String] = [],
        completionStatus: CompletionStatus? = .ongoing,
        isbn: String? = nil,
        publishedChapterCount: Int = 0,
        draftChapterCount: Int = 0,
        updatedAt: String? = nil,
        moderation: Moderation? = nil
    ) {
        self.id = id
        self.title = title
        self.isPublished = isPublished
        self.synopsis = synopsis
        self.coverUrl = coverUrl
        self.coverImageUrl = coverImageUrl
        self.genres = genres
        self.tags = tags
        self.completionStatus = completionStatus
        self.isbn = isbn
        self.publishedChapterCount = publishedChapterCount
        self.draftChapterCount = draftChapterCount
        self.updatedAt = updatedAt
        self.moderation = moderation
    }

    enum CodingKeys: String, CodingKey {
        case id, title, status, synopsis, coverUrl, coverImageUrl, genres, tags, completionStatus, isbn
        case publishedChapterCount, draftChapterCount, updatedAt, moderation
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeFlexibleID(forKey: .id)
        title = try container.decode(String.self, forKey: .title)
        let status = (try? container.decodeIfPresent(String.self, forKey: .status)) ?? nil
        isPublished = status?.lowercased() == "published"
        synopsis = ((try? container.decodeIfPresent(String.self, forKey: .synopsis)) ?? nil) ?? ""
        coverUrl = try? container.decodeIfPresent(String.self, forKey: .coverUrl)
        coverImageUrl = try? container.decodeIfPresent(String.self, forKey: .coverImageUrl)
        genres = ((try? container.decodeIfPresent([String].self, forKey: .genres)) ?? nil) ?? []
        tags = ((try? container.decodeIfPresent([String].self, forKey: .tags)) ?? nil) ?? []
        completionStatus = (try? container.decodeIfPresent(String.self, forKey: .completionStatus))
            .flatMap { $0 }
            .flatMap(CompletionStatus.init(rawValue:))
        isbn = try? container.decodeIfPresent(String.self, forKey: .isbn)
        publishedChapterCount = container.decodeCount(forKey: .publishedChapterCount)
        draftChapterCount = container.decodeCount(forKey: .draftChapterCount)
        updatedAt = try? container.decodeIfPresent(String.self, forKey: .updatedAt)
        moderation = (try? container.decodeIfPresent(Moderation.self, forKey: .moderation)) ?? nil
    }

    /// An administrator has taken the novel down: publishing is refused.
    public var isTakenDown: Bool {
        moderation?.isTakenDown ?? false
    }

    /// Whether the public `/covers/...` URL serves the uploaded cover: only
    /// while readers can see the novel. Otherwise only the author's
    /// `GET /manuscripts/{id}/cover` has it.
    public var isCoverPublic: Bool {
        isPublished && !isTakenDown
    }
}

/// Where the author's view of a cover comes from.
public enum ManuscriptCoverSource: Equatable, Sendable {
    /// A URL that needs no token: the public uploaded cover while readers can
    /// see the novel, or an external `https` cover URL.
    case image(URL)
    /// An uploaded cover readers cannot see yet: only
    /// `GET /manuscripts/{id}/cover` with the bearer token has it.
    case owner(novelId: String, path: String)
    case generated

    /// An uploaded cover wins over the cover URL, as for readers.
    public init(_ novel: Manuscript, novelsBaseURL: URL) {
        if let path = novel.coverImageUrl, Covers.isCoverPath(path) {
            if novel.isCoverPublic, let url = Covers.uploadedURL(path, novelsBaseURL: novelsBaseURL) {
                self = .image(url)
            } else {
                self = .owner(novelId: novel.id, path: path)
            }
        } else if let external = Covers.externalURL(novel.coverUrl) {
            self = .image(external)
        } else {
            self = .generated
        }
    }
}

/// Whether readers can open a chapter.
public enum ChapterStatus: String, Sendable {
    case draft
    case published
}

/// What readers see of a chapter, from the author's point of view.
public enum ChapterState: Equatable, Sendable {
    case draft
    case published
    /// Published, with saved edits readers do not see yet.
    case changesNotPublished
}

/// The publish action a chapter offers.
public enum PublishAction: Equatable, Sendable {
    case publish
    case publishChanges
}

/// A chapter in the author's list (`/manuscripts/{id}/chapters`), drafts included.
public struct ManuscriptChapter: Decodable, Equatable, Identifiable, Sendable {
    public let chapterId: String
    public let title: String
    /// Position, contiguous from 1.
    public let displayOrder: Int
    public let status: ChapterStatus
    public let hasUnpublishedChanges: Bool
    public let wordCount: Int
    public let updatedAt: String
    public let publishedAt: String?

    public var id: String { chapterId }

    public init(
        chapterId: String,
        title: String,
        displayOrder: Int,
        status: ChapterStatus = .draft,
        hasUnpublishedChanges: Bool = false,
        wordCount: Int = 0,
        updatedAt: String = "",
        publishedAt: String? = nil
    ) {
        self.chapterId = chapterId
        self.title = title
        self.displayOrder = displayOrder
        self.status = status
        self.hasUnpublishedChanges = hasUnpublishedChanges
        self.wordCount = wordCount
        self.updatedAt = updatedAt
        self.publishedAt = publishedAt
    }

    enum CodingKeys: String, CodingKey {
        case chapterId, title, displayOrder, status, hasUnpublishedChanges, wordCount, updatedAt, publishedAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        chapterId = try container.decodeFlexibleID(forKey: .chapterId)
        title = try container.decode(String.self, forKey: .title)
        displayOrder = try container.decode(Int.self, forKey: .displayOrder)
        // An unknown status must not show a chapter as published.
        guard let status = ChapterStatus(rawValue: try container.decode(String.self, forKey: .status)) else {
            throw DecodingError.dataCorruptedError(forKey: .status, in: container, debugDescription: "Unknown status.")
        }
        self.status = status
        hasUnpublishedChanges = ((try? container.decodeIfPresent(Bool.self, forKey: .hasUnpublishedChanges)) ?? nil)
            ?? false
        wordCount = container.decodeCount(forKey: .wordCount)
        updatedAt = ((try? container.decodeIfPresent(String.self, forKey: .updatedAt)) ?? nil) ?? ""
        publishedAt = try? container.decodeIfPresent(String.self, forKey: .publishedAt)
    }

    public var state: ChapterState {
        guard status == .published else { return .draft }
        return hasUnpublishedChanges ? .changesNotPublished : .published
    }

    /// "Publish" for a draft, "Publish changes" for pending edits, else `nil`.
    public var publishAction: PublishAction? {
        switch state {
        case .draft: .publish
        case .changesNotPublished: .publishChanges
        case .published: nil
        }
    }
}

/// Chapter order helpers, as the web app's `manuscripts.ts`.
public enum ChapterOrder {
    /// Moves one item; out-of-range positions return the list unchanged.
    public static func move<Item>(_ items: [Item], from: Int, to target: Int) -> [Item] {
        guard from != target, items.indices.contains(from), items.indices.contains(target) else { return items }
        var copy = items
        let item = copy.remove(at: from)
        copy.insert(item, at: target)
        return copy
    }

    /// True when `ids` lists every id of `reference` exactly once.
    public static func isPermutation(_ ids: [String], of reference: [String]) -> Bool {
        ids.count == reference.count && Set(ids).count == ids.count && Set(ids) == Set(reference)
    }

    /// The list after a saved reorder: the service's list when it holds every
    /// chapter once, else the order that was sent (never an emptied list).
    public static func afterReorder(reply: [ManuscriptChapter]?, sent: [ManuscriptChapter]) -> [ManuscriptChapter] {
        guard let reply, isPermutation(reply.map(\.chapterId), of: sent.map(\.chapterId)) else { return sent }
        return reply.sorted { $0.displayOrder < $1.displayOrder }
    }
}

/// Word counts as the novels service makes them: each Han, Hiragana,
/// Katakana or Hangul character is one word; other scripts (Latin, Sinhala, …)
/// count whitespace-separated words.
public enum WordCount {
    public static func count(_ text: String) -> Int {
        var words = 0
        var inWord = false
        for scalar in text.unicodeScalars {
            if isCharacterWord(scalar) {
                words += 1
                inWord = false
            } else if scalar.properties.isWhitespace {
                inWord = false
            } else if !inWord {
                words += 1
                inWord = true
            }
        }
        return words
    }

    private static let characterRanges: [ClosedRange<UInt32>] = [
        0x1100...0x11FF, 0x3040...0x309F, 0x30A0...0x30FF, 0x3130...0x318F, 0x31F0...0x31FF,
        0x3400...0x4DBF, 0x4E00...0x9FFF, 0xA960...0xA97F, 0xAC00...0xD7AF, 0xD7B0...0xD7FF,
        0xF900...0xFAFF, 0xFF66...0xFF9F, 0xFFA0...0xFFDC, 0x20000...0x3134F
    ]

    static func isCharacterWord(_ scalar: Unicode.Scalar) -> Bool {
        characterRanges.contains { $0.contains(scalar.value) }
    }
}
