import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A chapter's working draft (`GET`/`PUT /manuscripts/{id}/chapters/{cid}`):
/// the chapter model plus the body. `updatedAt` is the conflict check for
/// the next save, so it is required.
public struct ChapterDraft: Decodable, Equatable, Sendable {
    public let chapter: ManuscriptChapter
    public let body: String
    public let updatedAt: String

    public var title: String { chapter.title }

    public init(chapter: ManuscriptChapter, body: String) {
        self.chapter = chapter
        self.body = body
        updatedAt = chapter.updatedAt
    }

    enum CodingKeys: String, CodingKey { case body, updatedAt }

    public init(from decoder: Decoder) throws {
        chapter = try ManuscriptChapter(from: decoder)
        let container = try decoder.container(keyedBy: CodingKeys.self)
        body = try container.decode(String.self, forKey: .body)
        updatedAt = try container.decode(String.self, forKey: .updatedAt)
        guard !updatedAt.isEmpty else {
            throw DecodingError.dataCorruptedError(forKey: .updatedAt, in: container, debugDescription: "Empty.")
        }
    }
}

/// Body of `PUT /manuscripts/{id}/chapters/{cid}`.
public struct ChapterSaveInput: Equatable, Sendable {
    public let body: String
    /// Renames the chapter; `nil` keeps the title.
    public let title: String?
    /// The `updatedAt` of the last loaded or saved draft; `nil` overwrites ("Keep my text").
    public let baseUpdatedAt: String?

    public init(body: String, title: String? = nil, baseUpdatedAt: String?) {
        self.body = body
        self.title = title
        self.baseUpdatedAt = baseUpdatedAt
    }

    var json: [String: JSONValue] {
        var fields: [String: JSONValue] = ["body": .string(body)]
        if let title { fields["title"] = .string(title) }
        if let baseUpdatedAt { fields["baseUpdatedAt"] = .string(baseUpdatedAt) }
        return fields
    }
}

extension ManuscriptsService {
    public func draft(novelId: String, chapterId: String) async throws(ManuscriptRequestError) -> ChapterDraft {
        try await object(.json("GET", url(["manuscripts", novelId, "chapters", chapterId])), as: ChapterDraft.self)
    }

    /// The signed-in account, or `nil` when the session ended.
    public func currentUsername() async -> String? {
        await session.session?.username
    }

    /// Saves the working draft. Never changes what readers see; `409` when
    /// `baseUpdatedAt` is stale.
    public func save(
        novelId: String,
        chapterId: String,
        _ input: ChapterSaveInput
    ) async throws(ManuscriptRequestError) -> ChapterDraft {
        let request = jsonRequest("PUT", url(["manuscripts", novelId, "chapters", chapterId]), body: input.json)
        return try await object(request, as: ChapterDraft.self)
    }

    /// Uploads a cover as the raw body with its own `Content-Type` (not
    /// multipart). `transport` reports upload progress; the session still
    /// adds the token and renews it on `401`.
    public func uploadCover(
        novelId: String,
        image: Data,
        mediaType: CoverMediaType,
        transport: any HTTPTransport
    ) async throws(ManuscriptRequestError) -> Manuscript {
        var request = URLRequest.json("PUT", url(["manuscripts", novelId, "cover"]))
        request.setValue(mediaType.rawValue, forHTTPHeaderField: "Content-Type")
        request.httpBody = image
        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await session.send(request, via: transport)
        } catch {
            throw ManuscriptRequestError(error)
        }
        guard (200..<300).contains(response.statusCode) else {
            throw ManuscriptRequestError(.from(status: response.statusCode, data: data),
                                         field: NovelsService.field(in: data))
        }
        do {
            return try ResponseReading.object(data, status: response.statusCode, as: Manuscript.self)
        } catch {
            throw ManuscriptRequestError(error)
        }
    }

    /// Removes the uploaded cover; the novel falls back to its cover URL.
    public func deleteCover(novelId: String) async throws(ManuscriptRequestError) {
        _ = try await send(.json("DELETE", url(["manuscripts", novelId, "cover"])))
    }
}
