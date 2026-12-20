import Foundation

/// The author-set state of a novel.
public enum CompletionStatus: String, CaseIterable, Codable, Sendable {
    case ongoing
    case completed
    case hiatus
}

/// A reader's place in one novel, stored by the novels service.
public struct ReadingProgress: Decodable, Equatable, Sendable {
    public let novelId: String
    public let chapterId: String
    /// The chapter's current number among the published chapters.
    public let chapterNumber: Int?
    /// Scroll fraction within the chapter, 0 to 1; `nil` when not saved.
    public let position: Double?
    public let updatedAt: String?

    public init(novelId: String, chapterId: String, chapterNumber: Int?, position: Double?, updatedAt: String? = nil) {
        self.novelId = novelId
        self.chapterId = chapterId
        self.chapterNumber = chapterNumber
        self.position = position
        self.updatedAt = updatedAt
    }

    enum CodingKeys: String, CodingKey {
        case novelId, chapterId, chapterNumber, position, updatedAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        novelId = (try? container.decodeFlexibleID(forKey: .novelId)) ?? ""
        chapterId = try container.decodeFlexibleID(forKey: .chapterId)
        chapterNumber = try? container.decodeIfPresent(Int.self, forKey: .chapterNumber)
        position = (try? container.decodeIfPresent(Double.self, forKey: .position)).flatMap { $0 }
        updatedAt = try? container.decodeIfPresent(String.self, forKey: .updatedAt)
    }
}

/// A novel as the reader endpoints return it (`/novels`, `/novels/{id}`).
///
/// `id` and `title` are required; a novel without them is a malformed
/// response. Every other field falls back to an empty value when missing or
/// of the wrong type, as the web app does.
public struct Novel: Decodable, Equatable, Identifiable, Sendable {
    public let id: String
    public let title: String
    public let authorId: String?
    /// Pen name, else the author's subject.
    public let authorName: String?
    /// Plain text; empty when unset.
    public let synopsis: String
    /// External cover the author pasted.
    public let coverUrl: String?
    /// Uploaded cover, `/covers/{novelId}/{sha256}.{ext}` relative to the novels service.
    public let coverImageUrl: String?
    /// Genre slugs from `GET /genres`.
    public let genres: [String]
    public let tags: [String]
    /// `nil` when the service sent a value this app does not know.
    public let completionStatus: CompletionStatus?
    public let publishedChapterCount: Int
    public let latestChapterPublishedAt: String?
    /// How many readers have the novel in their library.
    public let favoriteCount: Int
    /// `GET /novels/{id}` only: whether the caller has the novel in their library.
    public let inLibrary: Bool
    /// `GET /novels/{id}` only: the caller's reading progress.
    public let progress: ReadingProgress?

    public init(
        id: String,
        title: String,
        authorId: String? = nil,
        authorName: String? = nil,
        synopsis: String = "",
        coverUrl: String? = nil,
        coverImageUrl: String? = nil,
        genres: [String] = [],
        tags: [String] = [],
        completionStatus: CompletionStatus? = .ongoing,
        publishedChapterCount: Int = 0,
        latestChapterPublishedAt: String? = nil,
        favoriteCount: Int = 0,
        inLibrary: Bool = false,
        progress: ReadingProgress? = nil
    ) {
        self.id = id
        self.title = title
        self.authorId = authorId
        self.authorName = authorName
        self.synopsis = synopsis
        self.coverUrl = coverUrl
        self.coverImageUrl = coverImageUrl
        self.genres = genres
        self.tags = tags
        self.completionStatus = completionStatus
        self.publishedChapterCount = publishedChapterCount
        self.latestChapterPublishedAt = latestChapterPublishedAt
        self.favoriteCount = favoriteCount
        self.inLibrary = inLibrary
        self.progress = progress
    }

    enum CodingKeys: String, CodingKey {
        case id, title, authorId, authorName, synopsis, coverUrl, coverImageUrl, genres, tags
        case completionStatus, publishedChapterCount, latestChapterPublishedAt, favoriteCount
        case inLibrary, progress
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeFlexibleID(forKey: .id)
        title = try container.decode(String.self, forKey: .title)
        authorId = try? container.decodeIfPresent(String.self, forKey: .authorId)
        authorName = try? container.decodeIfPresent(String.self, forKey: .authorName)
        synopsis = ((try? container.decodeIfPresent(String.self, forKey: .synopsis)) ?? nil) ?? ""
        coverUrl = try? container.decodeIfPresent(String.self, forKey: .coverUrl)
        coverImageUrl = try? container.decodeIfPresent(String.self, forKey: .coverImageUrl)
        genres = ((try? container.decodeIfPresent([String].self, forKey: .genres)) ?? nil) ?? []
        tags = ((try? container.decodeIfPresent([String].self, forKey: .tags)) ?? nil) ?? []
        completionStatus = (try? container.decodeIfPresent(String.self, forKey: .completionStatus))
            .flatMap { $0 }
            .flatMap(CompletionStatus.init(rawValue:))
        publishedChapterCount = container.decodeCount(forKey: .publishedChapterCount)
        latestChapterPublishedAt = try? container.decodeIfPresent(String.self, forKey: .latestChapterPublishedAt)
        favoriteCount = container.decodeCount(forKey: .favoriteCount)
        inLibrary = ((try? container.decodeIfPresent(Bool.self, forKey: .inLibrary)) ?? nil) ?? false
        progress = (try? container.decodeIfPresent(ReadingProgress.self, forKey: .progress)) ?? nil
    }

    /// The author's pen name, else their subject; `nil` when neither is set.
    public var authorLabel: String? {
        let name = authorName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !name.isEmpty { return name }
        let subject = authorId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return subject.isEmpty ? nil : subject
    }
}

/// One page of `GET /novels`.
public struct NovelPage: Equatable, Sendable {
    public let items: [Novel]
    /// Every novel matching the filters; the item count when the service sent none.
    public let total: Int
    public let offset: Int

    public init(items: [Novel], total: Int, offset: Int) {
        self.items = items
        self.total = total
        self.offset = offset
    }
}

/// A genre the catalog can filter by.
public struct Genre: Decodable, Equatable, Hashable, Identifiable, Sendable {
    public let slug: String
    public let name: String

    public var id: String { slug }

    public init(slug: String, name: String) {
        self.slug = slug
        self.name = name
    }

    /// The genre's name from `genres`, else the slug in words
    /// (`slice-of-life` reads "Slice of life").
    public static func name(for slug: String, in genres: [Genre]) -> String {
        if let known = genres.first(where: { $0.slug == slug }) { return known.name }
        let words = slug.replacingOccurrences(of: "-", with: " ").trimmingCharacters(in: .whitespaces)
        guard let first = words.first else { return slug }
        return first.uppercased() + words.dropFirst()
    }
}

/// A published chapter in the reader's table of contents. `number` counts
/// published chapters only (1, 2, 3, …) in reading order.
public struct PublishedChapter: Decodable, Equatable, Identifiable, Sendable {
    public let chapterId: String
    public let title: String
    public let number: Int
    public let publishedAt: String?
    public let wordCount: Int

    public var id: String { chapterId }

    public init(chapterId: String, title: String, number: Int, publishedAt: String? = nil, wordCount: Int = 0) {
        self.chapterId = chapterId
        self.title = title
        self.number = number
        self.publishedAt = publishedAt
        self.wordCount = wordCount
    }

    enum CodingKeys: String, CodingKey {
        case chapterId, title, number, publishedAt, wordCount
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        chapterId = try container.decodeFlexibleID(forKey: .chapterId)
        title = ((try? container.decodeIfPresent(String.self, forKey: .title)) ?? nil) ?? ""
        number = try container.decode(Int.self, forKey: .number)
        publishedAt = try? container.decodeIfPresent(String.self, forKey: .publishedAt)
        wordCount = container.decodeCount(forKey: .wordCount)
    }
}

/// A published chapter's text and its place among the published chapters.
public struct ChapterContent: Decodable, Equatable, Sendable {
    public let novelTitle: String
    public let chapterId: String
    public let title: String
    public let number: Int
    public let totalPublishedChapters: Int
    /// Adjacent published chapters in reading order; `nil` at either end.
    public let previousChapterId: String?
    public let nextChapterId: String?
    /// Plain text; never rendered as HTML.
    public let body: String
    public let wordCount: Int
    public let publishedAt: String?

    public init(
        novelTitle: String,
        chapterId: String,
        title: String,
        number: Int,
        totalPublishedChapters: Int,
        previousChapterId: String?,
        nextChapterId: String?,
        body: String,
        wordCount: Int = 0,
        publishedAt: String? = nil
    ) {
        self.novelTitle = novelTitle
        self.chapterId = chapterId
        self.title = title
        self.number = number
        self.totalPublishedChapters = totalPublishedChapters
        self.previousChapterId = previousChapterId
        self.nextChapterId = nextChapterId
        self.body = body
        self.wordCount = wordCount
        self.publishedAt = publishedAt
    }

    enum CodingKeys: String, CodingKey {
        case novelTitle, chapterId, title, number, totalPublishedChapters
        case previousChapterId, nextChapterId, body, wordCount, publishedAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        novelTitle = ((try? container.decodeIfPresent(String.self, forKey: .novelTitle)) ?? nil) ?? ""
        chapterId = try container.decodeFlexibleID(forKey: .chapterId)
        title = ((try? container.decodeIfPresent(String.self, forKey: .title)) ?? nil) ?? ""
        number = try container.decode(Int.self, forKey: .number)
        totalPublishedChapters = max(
            container.decodeCount(forKey: .totalPublishedChapters),
            (try? container.decode(Int.self, forKey: .number)) ?? 0
        )
        previousChapterId = try? container.decodeFlexibleIDIfPresent(forKey: .previousChapterId)
        nextChapterId = try? container.decodeFlexibleIDIfPresent(forKey: .nextChapterId)
        // A chapter without a body string is not readable content.
        body = try container.decode(String.self, forKey: .body)
        wordCount = container.decodeCount(forKey: .wordCount)
        publishedAt = try? container.decodeIfPresent(String.self, forKey: .publishedAt)
    }
}

extension KeyedDecodingContainer {
    /// An identifier sent as a string or a number.
    func decodeFlexibleID(forKey key: Key) throws -> String {
        if let text = try? decode(String.self, forKey: key), !text.isEmpty { return text }
        if let number = try? decode(Int.self, forKey: key) { return String(number) }
        throw DecodingError.dataCorruptedError(forKey: key, in: self, debugDescription: "Expected an identifier.")
    }

    func decodeFlexibleIDIfPresent(forKey key: Key) throws -> String? {
        guard contains(key), !((try? decodeNil(forKey: key)) ?? true) else { return nil }
        return try decodeFlexibleID(forKey: key)
    }

    /// A non-negative count, or 0 when missing or invalid.
    func decodeCount(forKey key: Key) -> Int {
        let value = ((try? decodeIfPresent(Int.self, forKey: key)) ?? nil) ?? 0
        return max(value, 0)
    }
}

/// Timestamps from the novels service, such as `2026-12-20T10:00:00.123456+00:00`.
public enum ServiceTime {
    /// The instant, or `nil` for a missing or unreadable value. Fractional
    /// seconds of any length are accepted; a time without a zone is UTC.
    public static func parse(_ value: String?) -> Date? {
        guard var text = value?.trimmingCharacters(in: .whitespaces), text.count >= 19 else { return nil }
        var fraction = 0.0
        if let dot = text.firstIndex(of: "."), dot > text.index(text.startIndex, offsetBy: 18) {
            let digits = text[text.index(after: dot)...].prefix { $0.isASCII && $0.isNumber }
            fraction = Double("0." + digits) ?? 0
            text.removeSubrange(dot..<text.index(text.index(after: dot), offsetBy: digits.count))
        }
        if text.count == 19 { text += "Z" }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: text).map { $0.addingTimeInterval(fraction) }
    }
}
