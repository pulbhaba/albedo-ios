import Foundation

/// A field of the novel form.
public enum NovelFormField: String, CaseIterable, Sendable {
    case title, synopsis, coverUrl, genres, tags, completionStatus, isbn
}

/// Why a novel form field is not accepted.
public enum NovelFieldError: Equatable, Sendable {
    case titleRequired
    /// Longer than `max` characters.
    case tooLong(max: Int)
    /// The cover URL is not a full `http` or `https` address.
    case invalidURL
    case tooManyGenres(max: Int)
    case tooManyTags(max: Int)
    case tagTooLong(max: Int)
    /// `409`: another novel has this ISBN.
    case isbnTaken
    /// The service's own message for a `400` naming the field.
    case server(String)
}

/// A JSON value in a request body built field by field.
public enum JSONValue: Encodable, Equatable, Sendable {
    case string(String)
    case strings([String])
    case bool(Bool)
    case null

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let value): try container.encode(value)
        case .strings(let values): try container.encode(values)
        case .bool(let value): try container.encode(value)
        case .null: try container.encodeNil()
        }
    }
}

/// The editable fields of a novel, with the rules the novels service
/// enforces (web `validateNovelForm`), so most errors show before saving.
public struct NovelForm: Equatable, Sendable {
    public static let maxTitleLength = 255
    public static let maxSynopsisLength = 5000
    public static let maxCoverURLLength = 500
    public static let maxISBNLength = 32
    public static let maxGenres = 3
    public static let maxTags = 10
    public static let maxTagLength = 30

    public var title: String
    public var synopsis: String
    public var coverUrl: String
    /// Genre slugs, in the order chosen.
    public var genres: [String]
    public var tags: [String]
    public var completionStatus: CompletionStatus
    public var isbn: String

    public init(
        title: String = "",
        synopsis: String = "",
        coverUrl: String = "",
        genres: [String] = [],
        tags: [String] = [],
        completionStatus: CompletionStatus = .ongoing,
        isbn: String = ""
    ) {
        self.title = title
        self.synopsis = synopsis
        self.coverUrl = coverUrl
        self.genres = genres
        self.tags = tags
        self.completionStatus = completionStatus
        self.isbn = isbn
    }

    public init(_ novel: Manuscript) {
        self.init(
            title: novel.title,
            synopsis: novel.synopsis,
            coverUrl: novel.coverUrl ?? "",
            genres: novel.genres,
            tags: novel.tags,
            completionStatus: novel.completionStatus ?? .ongoing,
            isbn: novel.isbn ?? ""
        )
    }

    // MARK: Editing

    /// Selects or clears a genre; a fourth genre is not added.
    public mutating func toggleGenre(_ slug: String) {
        if let index = genres.firstIndex(of: slug) {
            genres.remove(at: index)
        } else if genres.count < Self.maxGenres {
            genres.append(slug)
        }
    }

    /// Adds tags typed as one comma-separated string, skipping blanks and
    /// case-insensitive duplicates, up to the tag limit.
    public mutating func addTags(_ input: String) {
        for part in input.split(separator: ",", omittingEmptySubsequences: true) {
            let tag = Self.normalizedTag(String(part))
            guard !tag.isEmpty, tags.count < Self.maxTags,
                  !tags.contains(where: { $0.lowercased() == tag.lowercased() })
            else { continue }
            tags.append(tag)
        }
    }

    public mutating func removeTag(_ tag: String) {
        tags.removeAll { $0 == tag }
    }

    /// Collapses whitespace in a tag; empty when nothing is left.
    public static func normalizedTag(_ value: String) -> String {
        value.split { $0.isWhitespace }.joined(separator: " ")
    }

    // MARK: Validation

    /// The fields that break a rule. Lengths count Unicode scalars, as the service does.
    public func validate() -> [NovelFormField: NovelFieldError] {
        var errors: [NovelFormField: NovelFieldError] = [:]
        let title = trimmed(title)
        if title.isEmpty {
            errors[.title] = .titleRequired
        } else if title.unicodeScalars.count > Self.maxTitleLength {
            errors[.title] = .tooLong(max: Self.maxTitleLength)
        }
        if trimmed(synopsis).unicodeScalars.count > Self.maxSynopsisLength {
            errors[.synopsis] = .tooLong(max: Self.maxSynopsisLength)
        }
        let cover = trimmed(coverUrl)
        if !cover.isEmpty, !Self.isWebURL(cover) {
            errors[.coverUrl] = .invalidURL
        } else if cover.unicodeScalars.count > Self.maxCoverURLLength {
            errors[.coverUrl] = .tooLong(max: Self.maxCoverURLLength)
        }
        if genres.count > Self.maxGenres {
            errors[.genres] = .tooManyGenres(max: Self.maxGenres)
        }
        if tags.count > Self.maxTags {
            errors[.tags] = .tooManyTags(max: Self.maxTags)
        } else if tags.contains(where: { $0.unicodeScalars.count > Self.maxTagLength }) {
            errors[.tags] = .tagTooLong(max: Self.maxTagLength)
        }
        if trimmed(isbn).unicodeScalars.count > Self.maxISBNLength {
            errors[.isbn] = .tooLong(max: Self.maxISBNLength)
        }
        return errors
    }

    static func isWebURL(_ value: String) -> Bool {
        guard let components = URLComponents(string: value),
              let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = components.host, !host.isEmpty
        else { return false }
        return true
    }

    // MARK: Payloads

    /// The `POST /manuscripts` body; empty optional values are left out.
    public func createBody() -> [String: JSONValue] {
        var body: [String: JSONValue] = [
            "title": .string(trimmed(title)),
            "genres": .strings(genres),
            "tags": .strings(cleanTags),
            "completionStatus": .string(completionStatus.rawValue)
        ]
        for (key, value) in [("synopsis", synopsis), ("coverUrl", coverUrl), ("isbn", isbn)] {
            let value = trimmed(value)
            if !value.isEmpty { body[key] = .string(value) }
        }
        return body
    }

    /// The `PATCH /manuscripts/{id}` body: only the fields that differ from
    /// `original`. Clearing the synopsis, cover URL or ISBN sends `null`.
    /// Empty when nothing changed.
    public func updateBody(from original: NovelForm) -> [String: JSONValue] {
        var body: [String: JSONValue] = [:]
        if trimmed(title) != trimmed(original.title) {
            body["title"] = .string(trimmed(title))
        }
        // `null` clears these.
        let clearable: [String: (now: String, before: String)] = [
            "synopsis": (synopsis, original.synopsis),
            "coverUrl": (coverUrl, original.coverUrl),
            "isbn": (isbn, original.isbn)
        ]
        for (key, pair) in clearable where trimmed(pair.now) != trimmed(pair.before) {
            body[key] = trimmed(pair.now).isEmpty ? .null : .string(trimmed(pair.now))
        }
        if genres != original.genres {
            body["genres"] = .strings(genres)
        }
        if cleanTags != original.tags.map(Self.normalizedTag).filter({ !$0.isEmpty }) {
            body["tags"] = .strings(cleanTags)
        }
        if completionStatus != original.completionStatus {
            body["completionStatus"] = .string(completionStatus.rawValue)
        }
        return body
    }

    /// Whether saving would change anything.
    public func hasChanges(from original: NovelForm) -> Bool {
        !updateBody(from: original).isEmpty
    }

    private var cleanTags: [String] {
        tags.map(Self.normalizedTag).filter { !$0.isEmpty }
    }

    private func trimmed(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// A rejected create or update, mapped for the form: an error under one
/// field, or a message for the whole form.
public enum NovelFormFailure: Equatable, Sendable {
    case field(NovelFormField, NovelFieldError)
    case general(ContentError)

    /// `400` with a `field` of the form goes under that field with the
    /// service's message; `409` is the ISBN used by another novel.
    public init(_ failure: ManuscriptRequestError) {
        switch failure.error.statusCode {
        case 400:
            if let name = failure.field, let field = NovelFormField(rawValue: name) {
                let message = failure.error.serverMessage
                self = .field(field, message.isEmpty ? .server("") : .server(message))
                return
            }
        case 409:
            self = .field(.isbn, .isbnTaken)
            return
        default:
            break
        }
        self = .general(ContentError(failure.error))
    }
}

/// Deleting a novel needs its title typed exactly (surrounding spaces ignored).
public enum NovelDeletion {
    public static func isConfirmed(typed: String, title: String) -> Bool {
        let typed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        return !typed.isEmpty && typed == title.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
