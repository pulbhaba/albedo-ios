import Foundation

/// A novel's moderation: `published` or `taken_down`, with the last administrator's action.
public struct NovelModeration: Decodable, Equatable, Sendable {
    public enum State: String, Decodable, Sendable, CaseIterable {
        case published
        case takenDown = "taken_down"
    }

    public let state: State
    /// The takedown reason the author sees; `nil` while published.
    public let reason: String?
    /// When an administrator last took the novel down or restored it (`at`).
    public let actedAt: String?
    /// The administrator who did (`by`, a token subject).
    public let actedBy: String?

    public init(state: State, reason: String? = nil, actedAt: String? = nil, actedBy: String? = nil) {
        self.state = state
        self.reason = reason
        self.actedAt = actedAt
        self.actedBy = actedBy
    }

    enum CodingKeys: String, CodingKey {
        case state, reason
        case actedAt = "at"
        case actedBy = "by"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        state = try container.decode(State.self, forKey: .state)
        reason = try? container.decodeIfPresent(String.self, forKey: .reason)
        actedAt = try? container.decodeIfPresent(String.self, forKey: .actedAt)
        actedBy = try? container.decodeIfPresent(String.self, forKey: .actedBy)
    }
}

/// A published chapter of a moderated novel; `number` counts published chapters from 1.
public struct ModeratedChapter: Decodable, Equatable, Identifiable, Sendable {
    public var id: String { chapterId }

    public let chapterId: String
    public let number: Int
    public let title: String
    public let publishedAt: String?
    public let lastPublishedAt: String?

    public init(chapterId: String, number: Int, title: String, publishedAt: String? = nil,
                lastPublishedAt: String? = nil) {
        self.chapterId = chapterId
        self.number = number
        self.title = title
        self.publishedAt = publishedAt
        self.lastPublishedAt = lastPublishedAt
    }

    enum CodingKeys: String, CodingKey {
        case chapterId, number, title, publishedAt, lastPublishedAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        chapterId = try container.decodeFlexibleID(forKey: .chapterId)
        number = try container.decode(Int.self, forKey: .number)
        title = ((try? container.decodeIfPresent(String.self, forKey: .title)) ?? nil) ?? ""
        publishedAt = try? container.decodeIfPresent(String.self, forKey: .publishedAt)
        lastPublishedAt = try? container.decodeIfPresent(String.self, forKey: .lastPublishedAt)
    }
}

/// A novel as administrators see it (`/moderation/novels`): published at
/// least once, never its drafts. `chapters` comes only from the detail
/// endpoint. `moderation` is required: without it the state is unknown.
public struct ModeratedNovel: Decodable, Equatable, Identifiable, Sendable {
    public var id: String { novel.id }

    /// The reader fields (title, author, synopsis, genres, counts).
    public let novel: Novel
    public let isbn: String?
    public let createdAt: String?
    public let updatedAt: String?
    public let moderation: NovelModeration
    public let chapters: [ModeratedChapter]?

    public init(
        novel: Novel,
        moderation: NovelModeration,
        chapters: [ModeratedChapter]? = nil,
        isbn: String? = nil,
        createdAt: String? = nil,
        updatedAt: String? = nil
    ) {
        self.novel = novel
        self.moderation = moderation
        self.chapters = chapters
        self.isbn = isbn
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    enum CodingKeys: String, CodingKey {
        case isbn, createdAt, updatedAt, moderation, chapters
    }

    public init(from decoder: Decoder) throws {
        novel = try Novel(from: decoder)
        let container = try decoder.container(keyedBy: CodingKeys.self)
        moderation = try container.decode(NovelModeration.self, forKey: .moderation)
        chapters = try container.decodeIfPresent([ModeratedChapter].self, forKey: .chapters)
        isbn = try? container.decodeIfPresent(String.self, forKey: .isbn)
        createdAt = try? container.decodeIfPresent(String.self, forKey: .createdAt)
        updatedAt = try? container.decodeIfPresent(String.self, forKey: .updatedAt)
    }

    public var isTakenDown: Bool {
        moderation.state == .takenDown
    }

    /// The pen name, else the author ID; `nil` when neither is known.
    public var author: String? {
        if let name = novel.authorName.map(AdminRules.trimmed), !name.isEmpty { return name }
        if let id = novel.authorId, !AdminRules.trimmed(id).isEmpty { return id }
        return nil
    }

    /// The same novel with another chapter list (an action's answer has none).
    public func with(chapters: [ModeratedChapter]?) -> ModeratedNovel {
        ModeratedNovel(novel: novel, moderation: moderation, chapters: chapters, isbn: isbn,
                       createdAt: createdAt, updatedAt: updatedAt)
    }
}

/// The filters of the moderated novel list; `nil` means any state.
public struct NovelFilters: Equatable, Hashable, Sendable {
    public var query: String
    public var state: NovelModeration.State?

    public init(query: String = "", state: NovelModeration.State? = nil) {
        self.query = query
        self.state = state
    }

    /// The search text as sent: trimmed and cut to `AdminRules.maxQuery` characters.
    public var searchText: String {
        String(AdminRules.trimmed(query).prefix(AdminRules.maxQuery))
    }

    public var isFiltered: Bool {
        !searchText.isEmpty || state != nil
    }
}

/// A genre as administrators see it: retired ones too, with how many novels use it.
public struct ModerationGenre: Decodable, Equatable, Identifiable, Sendable {
    public var id: String { slug }

    public let slug: String
    public let name: String
    public let retired: Bool
    public let novelCount: Int

    public init(slug: String, name: String, retired: Bool = false, novelCount: Int = 0) {
        self.slug = slug
        self.name = name
        self.retired = retired
        self.novelCount = novelCount
    }

    enum CodingKeys: String, CodingKey {
        case slug, name, retired, novelCount
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        slug = try container.decode(String.self, forKey: .slug)
        name = try container.decode(String.self, forKey: .name)
        retired = try container.decode(Bool.self, forKey: .retired)
        novelCount = container.decodeCount(forKey: .novelCount)
    }
}
