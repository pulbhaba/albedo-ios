import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A failed moderation request, with the `field` of a `400 validation_error`.
public struct ModerationRequestError: Error, Equatable, Sendable {
    public let error: APIError
    public let field: String?

    public init(_ error: APIError, field: String? = nil) {
        self.error = error
        self.field = field
    }
}

/// The moderation and genre endpoints of the novels service (`ROLE_ADMIN`;
/// novels published at least once, never drafts). Every request goes
/// through the session. Bodies are read strictly: a list is empty only for
/// `204` or an explicit `{"items": []}`, and an action must answer with the
/// changed object, so a broken answer is never an empty list or an action
/// that looks done.
public struct ModerationService: Sendable {
    public let baseURL: URL
    let session: SessionManager

    public init(configuration: AppConfiguration, session: SessionManager) {
        baseURL = configuration.novelsBaseURL
        self.session = session
    }

    // MARK: Novels

    /// One page (0-based) of novels matching `filters`, most recently updated first.
    public func novels(
        _ filters: NovelFilters,
        page: Int,
        size: Int = ModerationRules.pageSize
    ) async throws(ModerationRequestError) -> AdminPage<ModeratedNovel> {
        var query: [(String, String)] = []
        if !filters.searchText.isEmpty { query.append(("q", filters.searchText)) }
        if let state = filters.state { query.append(("state", state.rawValue)) }
        query.append(("limit", String(size)))
        query.append(("offset", String(page * size)))
        let (data, response) = try await send(.json("GET", url(["moderation", "novels"], query: query)))
        do {
            let body = try ResponseReading.page(data, status: response.statusCode, of: ModeratedNovel.self)
            return AdminPage(items: body.items, total: body.total ?? page * size + body.items.count)
        } catch {
            throw ModerationRequestError(error)
        }
    }

    /// The novel with its published chapters; an answer without `chapters` is malformed.
    public func novel(_ id: String) async throws(ModerationRequestError) -> ModeratedNovel {
        let novel: ModeratedNovel = try await object(.json("GET", url(["moderation", "novels", id])))
        guard novel.chapters != nil else { throw ModerationRequestError(.invalidResponse) }
        return novel
    }

    /// A published chapter's text, also while the novel is taken down.
    public func chapter(novelId: String, chapterId: String) async throws(ModerationRequestError) -> ChapterContent {
        try await object(.json("GET", url(["moderation", "novels", novelId, "chapters", chapterId])))
    }

    /// Takes the novel down, or replaces the reason of one already taken down.
    public func takedown(novelId: String, reason: String) async throws(ModerationRequestError) -> ModeratedNovel {
        let body = ["reason": AdminRules.trimmed(reason)]
        return try await object(jsonRequest("POST", url(["moderation", "novels", novelId, "takedown"]), body: body))
    }

    public func restore(novelId: String) async throws(ModerationRequestError) -> ModeratedNovel {
        try await object(.json("POST", url(["moderation", "novels", novelId, "restore"])))
    }

    // MARK: Genres

    /// Every genre, retired ones included, in display order.
    public func genres() async throws(ModerationRequestError) -> [ModerationGenre] {
        let (data, response) = try await send(.json("GET", url(["moderation", "genres"])))
        do {
            return try ResponseReading.page(data, status: response.statusCode, of: ModerationGenre.self).items
        } catch {
            throw ModerationRequestError(error)
        }
    }

    /// Adds a genre at the end; `409` when the slug exists.
    public func createGenre(slug: String, name: String) async throws(ModerationRequestError) -> ModerationGenre {
        try await object(jsonRequest("POST", url(["moderation", "genres"]), body: ["slug": slug, "name": name]))
    }

    /// Renames a genre, retires it or brings it back; only the given fields are sent.
    public func updateGenre(
        slug: String,
        name: String? = nil,
        retired: Bool? = nil
    ) async throws(ModerationRequestError) -> ModerationGenre {
        var body: [String: JSONValue] = [:]
        if let name { body["name"] = .string(name) }
        if let retired { body["retired"] = .bool(retired) }
        return try await object(jsonRequest("PATCH", url(["moderation", "genres", slug]), body: body))
    }

    // MARK: Plumbing

    func url(_ segments: [String], query: [(String, String)] = []) -> URL {
        let path = segments.map { "/" + FormEncoding.encode($0) }.joined()
        let base = baseURL.appending(apiPath: path)
        guard !query.isEmpty, var components = URLComponents(url: base, resolvingAgainstBaseURL: false) else {
            return base
        }
        components.percentEncodedQuery = FormEncoding.encode(query)
        return components.url ?? base
    }

    func jsonRequest(_ method: String, _ url: URL, body: some Encodable) -> URLRequest {
        var request = URLRequest.json(method, url)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        request.httpBody = (try? encoder.encode(body)) ?? Data("{}".utf8)
        return request
    }

    /// Sends the request; a non-success status is an error with the service's `field`.
    func send(_ request: URLRequest) async throws(ModerationRequestError) -> (Data, HTTPURLResponse) {
        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await session.send(request)
        } catch {
            throw ModerationRequestError(error)
        }
        guard (200..<300).contains(response.statusCode) else {
            throw ModerationRequestError(.from(status: response.statusCode, data: data),
                                         field: NovelsService.field(in: data))
        }
        return (data, response)
    }

    func object<Value: Decodable>(_ request: URLRequest) async throws(ModerationRequestError) -> Value {
        let (data, response) = try await send(request)
        do {
            return try ResponseReading.object(data, status: response.statusCode, as: Value.self)
        } catch {
            throw ModerationRequestError(error)
        }
    }
}
