import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The reader endpoints of the novels service (`ROLE_USER`): catalog,
/// genres, novel pages, published chapters, reading progress and the
/// library toggle. Every request carries the session's bearer token.
public struct NovelsService: Sendable {
    public let baseURL: URL
    private let session: SessionManager

    public init(configuration: AppConfiguration, session: SessionManager) {
        baseURL = configuration.novelsBaseURL
        self.session = session
    }

    // MARK: Requests (internal for tests)

    func url(_ segments: [String], query: [URLQueryItem] = []) -> URL {
        let path = segments.map { "/" + FormEncoding.encode($0) }.joined()
        let base = baseURL.appending(apiPath: path)
        guard !query.isEmpty, var components = URLComponents(url: base, resolvingAgainstBaseURL: false) else {
            return base
        }
        components.percentEncodedQuery = query
            .map { "\(FormEncoding.encode($0.name))=\(FormEncoding.encode($0.value ?? ""))" }
            .joined(separator: "&")
        return components.url ?? base
    }

    func catalogRequest(_ filters: CatalogFilters, offset: Int) -> URLRequest {
        .json("GET", url(["novels"], query: filters.queryItems(offset: offset)))
    }

    func progressRequest(_ input: ProgressInput) throws(APIError) -> URLRequest {
        do {
            return try URLRequest.json(
                "PUT",
                url(["novels", input.novelId, "progress"]),
                body: ProgressBody(chapterId: input.chapterId, position: input.position)
            )
        } catch {
            throw .invalidResponse
        }
    }

    // MARK: Catalog

    /// One page of the catalog.
    public func novels(_ filters: CatalogFilters, offset: Int) async throws(CatalogRequestError) -> NovelPage {
        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await session.send(catalogRequest(filters, offset: offset))
        } catch {
            throw CatalogRequestError(error)
        }
        guard (200..<300).contains(response.statusCode) else {
            throw CatalogRequestError(.from(status: response.statusCode, data: data), field: Self.field(in: data))
        }
        do {
            let page = try ResponseReading.page(data, status: response.statusCode, of: Novel.self)
            return NovelPage(items: page.items, total: page.total ?? page.items.count, offset: page.offset ?? offset)
        } catch {
            throw CatalogRequestError(error)
        }
    }

    /// The genres to filter by.
    public func genres() async throws(APIError) -> [Genre] {
        let (data, response) = try await checked(.json("GET", url(["genres"])))
        return try ResponseReading.page(data, status: response.statusCode, of: Genre.self).items
    }

    // MARK: Novel page

    /// The novel with the caller's `inLibrary` and `progress`. A hidden or
    /// missing novel, or one with no published chapters, is `404`.
    public func novel(_ id: String) async throws(APIError) -> Novel {
        let (data, response) = try await checked(.json("GET", url(["novels", id])))
        return try ResponseReading.object(data, status: response.statusCode, as: Novel.self)
    }

    /// The published chapters in reading order.
    public func chapters(novelId: String) async throws(APIError) -> [PublishedChapter] {
        let (data, response) = try await checked(.json("GET", url(["novels", novelId, "chapters"])))
        return try ResponseReading.page(data, status: response.statusCode, of: PublishedChapter.self).items
            .sorted { $0.number < $1.number }
    }

    public func chapter(novelId: String, chapterId: String) async throws(APIError) -> ChapterContent {
        let (data, response) = try await checked(.json("GET", url(["novels", novelId, "chapters", chapterId])))
        return try ResponseReading.object(data, status: response.statusCode, as: ChapterContent.self)
    }

    // MARK: Progress

    /// The caller's progress in a novel, or `nil` when there is none: `204`
    /// with no body, or `404` from services that predate the `204` answer.
    public func progress(novelId: String) async throws(APIError) -> ReadingProgress? {
        let (data, response) = try await session.send(.json("GET", url(["novels", novelId, "progress"])))
        switch response.statusCode {
        case 204, 404:
            return nil
        case 200..<300:
            // A `200` must carry the progress; an unreadable one is not "none".
            return try ResponseReading.object(data, status: response.statusCode, as: ReadingProgress.self)
        default:
            throw .from(status: response.statusCode, data: data)
        }
    }

    /// Replaces the caller's progress in a novel (last write wins).
    public func saveProgress(_ input: ProgressInput) async throws(APIError) {
        _ = try await checked(progressRequest(input))
    }

    // MARK: Library

    /// The caller's library in the service's order. Taken-down and
    /// unpublished novels are left out by the service.
    public func library() async throws(APIError) -> [LibraryNovel] {
        let (data, response) = try await checked(.json("GET", url(["library"])))
        return try ResponseReading.page(data, status: response.statusCode, of: LibraryNovel.self).items
    }

    /// The chapter "Start reading" opens: chapter 1, or `nil` when nothing is published.
    public func firstChapterId(of item: LibraryNovel) async throws(APIError) -> String? {
        if let latest = item.latestChapter, latest.number == 1 { return latest.chapterId }
        return try await chapters(novelId: item.id).first?.chapterId
    }

    /// Adds the novel to (`true`) or removes it from the caller's library. Both are idempotent.
    public func setInLibrary(_ inLibrary: Bool, novelId: String) async throws(APIError) {
        _ = try await checked(.json(inLibrary ? "PUT" : "DELETE", url(["library", novelId, "favorite"])))
    }

    // MARK: Plumbing

    private func checked(_ request: URLRequest) async throws(APIError) -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.send(request)
        guard (200..<300).contains(response.statusCode) else {
            throw .from(status: response.statusCode, data: data)
        }
        return (data, response)
    }

    /// The `field` of a novels-service `400 validation_error` body.
    static func field(in data: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let field = object["field"] as? String, !field.isEmpty
        else { return nil }
        return field
    }
}

/// Body of `PUT /novels/{id}/progress`.
private struct ProgressBody: Encodable {
    let chapterId: String
    let position: Double?

    enum CodingKeys: String, CodingKey { case chapterId, position }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(chapterId, forKey: .chapterId)
        // `null` (not a missing key) when the position is unknown.
        try container.encode(position, forKey: .position)
    }
}
