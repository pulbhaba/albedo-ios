import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A failed writer request, with the `field` of a `400 validation_error`.
public struct ManuscriptRequestError: Error, Equatable, Sendable {
    public let error: APIError
    public let field: String?

    public init(_ error: APIError, field: String? = nil) {
        self.error = error
        self.field = field
    }
}

/// The writer endpoints of the novels service (`ROLE_EDITOR`, own novels
/// only; another author's novel is `404`). Every request carries the
/// session's bearer token. Lists are read strictly: `204` or
/// `{"items": [...]}`; any other body is an error, never "empty".
public struct ManuscriptsService: Sendable {
    /// Novels per `GET /manuscripts` request.
    public static let pageSize = 100
    /// Pages read for one list at most (a safety stop for a service that never ends).
    static let maxPages = 50

    public let baseURL: URL
    let session: SessionManager

    public init(configuration: AppConfiguration, session: SessionManager) {
        baseURL = configuration.novelsBaseURL
        self.session = session
    }

    // MARK: Novels

    /// Every novel of the caller, as the service orders them.
    public func manuscripts() async throws(ManuscriptRequestError) -> [Manuscript] {
        var items: [Manuscript] = []
        var seen = Set<String>()
        for _ in 0..<Self.maxPages {
            let query = [URLQueryItem(name: "limit", value: String(Self.pageSize)),
                         URLQueryItem(name: "offset", value: String(items.count))]
            let (data, response) = try await send(.json("GET", url(["manuscripts"], query: query)))
            let page: ResponseReading.Page<Manuscript>
            do {
                page = try ResponseReading.page(data, status: response.statusCode, of: Manuscript.self)
            } catch {
                throw ManuscriptRequestError(error)
            }
            let fresh = page.items.filter { seen.insert($0.id).inserted }
            items += fresh
            // A short page, a page with nothing new, or the total reached ends
            // the list; without a total, full pages keep it going.
            if fresh.isEmpty || page.items.count < Self.pageSize { return items }
            if let total = page.total, items.count >= total { return items }
        }
        return items
    }

    public func manuscript(_ id: String) async throws(ManuscriptRequestError) -> Manuscript {
        try await object(.json("GET", url(["manuscripts", id])), as: Manuscript.self)
    }

    /// Creates a novel from `NovelForm.createBody()`.
    public func create(body: [String: JSONValue]) async throws(ManuscriptRequestError) -> Manuscript {
        try await object(jsonRequest("POST", url(["manuscripts"]), body: body), as: Manuscript.self)
    }

    /// Sends only the changed fields (`NovelForm.updateBody(from:)`).
    public func update(_ id: String, body: [String: JSONValue]) async throws(ManuscriptRequestError) -> Manuscript {
        try await object(jsonRequest("PATCH", url(["manuscripts", id]), body: body), as: Manuscript.self)
    }

    /// Deletes the novel with its chapters, versions and library entries.
    public func delete(_ id: String) async throws(ManuscriptRequestError) {
        _ = try await send(.json("DELETE", url(["manuscripts", id])))
    }

    // MARK: Chapters

    /// The chapters in display order, drafts included.
    public func chapters(novelId: String) async throws(ManuscriptRequestError) -> [ManuscriptChapter] {
        let (data, response) = try await send(.json("GET", url(["manuscripts", novelId, "chapters"])))
        do {
            return try ResponseReading.page(data, status: response.statusCode, of: ManuscriptChapter.self).items
                .sorted { $0.displayOrder < $1.displayOrder }
        } catch {
            throw ManuscriptRequestError(error)
        }
    }

    /// Appends an untitled chapter.
    public func createChapter(novelId: String) async throws(ManuscriptRequestError) -> ManuscriptChapter {
        let request = jsonRequest("POST", url(["manuscripts", novelId, "chapters"]), body: [String: JSONValue]())
        return try await object(request, as: ManuscriptChapter.self)
    }

    /// Saves a new order (`chapterIds` lists every chapter once) and returns
    /// the service's list, or `nil` when the answer had no usable list.
    public func reorder(
        novelId: String,
        chapterIds: [String]
    ) async throws(ManuscriptRequestError) -> [ManuscriptChapter]? {
        let request = jsonRequest(
            "PUT",
            url(["manuscripts", novelId, "chapters", "order"]),
            body: ["chapterIds": JSONValue.strings(chapterIds)]
        )
        let (data, response) = try await send(request)
        return try? ResponseReading.page(data, status: response.statusCode, of: ManuscriptChapter.self).items
    }

    public func publish(novelId: String, chapterId: String) async throws(ManuscriptRequestError) -> ManuscriptChapter {
        try await object(.json("POST", url(["manuscripts", novelId, "chapters", chapterId, "publish"])),
                         as: ManuscriptChapter.self)
    }

    public func unpublish(
        novelId: String,
        chapterId: String
    ) async throws(ManuscriptRequestError) -> ManuscriptChapter {
        try await object(.json("POST", url(["manuscripts", novelId, "chapters", chapterId, "unpublish"])),
                         as: ManuscriptChapter.self)
    }

    public func deleteChapter(novelId: String, chapterId: String) async throws(ManuscriptRequestError) {
        _ = try await send(.json("DELETE", url(["manuscripts", novelId, "chapters", chapterId])))
    }

    // MARK: Covers

    /// The author's uploaded cover through the bearer route, or `nil` when
    /// there is none (`404`). Public `/covers/...` URLs answer `404` until
    /// readers can see the novel.
    public func ownerCover(novelId: String) async throws(ManuscriptRequestError) -> Data? {
        var request = URLRequest.json("GET", url(["manuscripts", novelId, "cover"]))
        request.setValue("image/*", forHTTPHeaderField: "Accept")
        do {
            let (data, _) = try await send(request)
            return data.isEmpty ? nil : data
        } catch where error.error.statusCode == 404 {
            return nil
        }
    }

    // MARK: Plumbing

    func url(_ segments: [String], query: [URLQueryItem] = []) -> URL {
        let path = segments.map { "/" + FormEncoding.encode($0) }.joined()
        let base = baseURL.appending(apiPath: path)
        guard !query.isEmpty, var components = URLComponents(url: base, resolvingAgainstBaseURL: false) else {
            return base
        }
        components.queryItems = query
        return components.url ?? base
    }

    func jsonRequest(_ method: String, _ url: URL, body: [String: JSONValue]) -> URLRequest {
        var request = URLRequest.json(method, url)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        request.httpBody = (try? encoder.encode(body)) ?? Data("{}".utf8)
        return request
    }

    /// Sends the request; a non-success status is an error with the service's `field`.
    func send(_ request: URLRequest) async throws(ManuscriptRequestError) -> (Data, HTTPURLResponse) {
        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await session.send(request)
        } catch {
            throw ManuscriptRequestError(error)
        }
        guard (200..<300).contains(response.statusCode) else {
            throw ManuscriptRequestError(.from(status: response.statusCode, data: data),
                                         field: NovelsService.field(in: data))
        }
        return (data, response)
    }

    func object<Value: Decodable>(
        _ request: URLRequest,
        as type: Value.Type
    ) async throws(ManuscriptRequestError) -> Value {
        let (data, response) = try await send(request)
        do {
            return try ResponseReading.object(data, status: response.statusCode, as: type)
        } catch {
            throw ManuscriptRequestError(error)
        }
    }
}
