import Foundation

public enum WebAsset: String, Sendable {
    case mediaStyles = "media.css"
    case mediaScript = "media.js"
    case pageTurnScript = "pageturn.js"
    case settingsScript = "settings.js"
}

public enum RecommendationPrompt: String, Sendable { case favorite, surprise, escape, starter }
public enum JobAction: String, Sendable { case cancel, delete, dismiss }
public enum AidokuAction: String, Sendable { case remove, login, logout, reset, update }
public enum SyncService: String, Sendable { case audiobookshelf, bookorbit }
public enum TrackerService: String, Sendable { case anilist, hardcover }
public enum ConnectionAction: String, Sendable { case test, save }
public enum ConnectionType: String, Sendable { case torbox, indexer, prowlarr, hydra, server }

public struct ReaderOptions: Codable, Sendable {
    public var inline: Bool
    public var width: Int?
    public var layout: String?
    public var ocr: Bool
    public var language: String?

    public init(inline: Bool = true, width: Int? = nil, layout: String? = nil,
                ocr: Bool = false, language: String? = nil) {
        self.inline = inline
        self.width = width
        self.layout = layout
        self.ocr = ocr
        self.language = language
    }

    fileprivate func query(image: Bool) -> [URLQueryItem] {
        var items: [URLQueryItem] = []
        if let width { items.append(.init(name: "w", value: String(width))) }
        if let layout { items.append(.init(name: "layout", value: layout)) }
        if !image {
            if inline { items.append(.init(name: "inline", value: "1")) }
            if ocr { items.append(.init(name: "ocr", value: "1")) }
            if let language { items.append(.init(name: "lang", value: language)) }
        }
        return items
    }
}

public struct ReleaseSelection: Sendable {
    public var id: String
    public var catalogID: String?
    public var language: String?
    public var book: JSONObject?
    /// Keeps the copy that is there already and saves this release as a further version.
    public var another: Bool

    public init(id: String, catalogID: String? = nil, language: String? = nil, book: JSONObject? = nil,
                another: Bool = false) {
        self.id = id
        self.catalogID = catalogID
        self.language = language
        self.book = book
        self.another = another
    }

    fileprivate var body: JSONObject {
        ["id": .string(id), "catalogId": catalogID.map(JSONValue.string),
         "lang": language.map(JSONValue.string), "book": book.map(JSONValue.object),
         "another": another ? .bool(true) : nil].compactMapValues { $0 }
    }
}

public extension AIOBooksClient {
    func homePage() async throws -> ResourceResponse { try await resource("/") }

    func webAsset(_ asset: WebAsset) async throws -> ResourceResponse {
        try await resource("/static/" + asset.rawValue)
    }

    func catalog(kind: BookKind? = nil, query: String? = nil) async throws -> CatalogResponse {
        try await post("/catalog", fields(["kind": kind?.rawValue, "q": query]))
    }

    func play(catalogID: String, kind: BookKind, language: String, fallback: String = "", repick: Bool = false) async throws -> CatalogPlayResponse {
        var body = fields(["catalogId": catalogID, "kind": kind == .manga ? BookKind.comic.rawValue : kind.rawValue, "lang": language, "fallbackLang": fallback.isEmpty ? nil : fallback])
        if repick { body["repick"] = .bool(true) }
        return try await post("/play", body)
    }

    func libraryCatalog(itemID: String, language: String = "", fallback: String = "") async throws -> BookDetail {
        try await post("/library/catalog", fields(["id": itemID, "lang": language.isEmpty ? nil : language,
                                                   "fallbackLang": fallback.isEmpty ? nil : fallback]))
    }

    func admin(_ path: String, body: JSONObject = [:]) async throws -> JSONObject {
        try await post("/admin/" + path, body)
    }

    func detail(id: String) async throws -> BookDetail {
        try await post("/detail", fields(["id": id]))
    }

    /// The own profile picture as base64; empty without one. `action` is nil to read, "set" or "clear".
    func avatar(action: String? = nil, image: String? = nil) async throws -> AvatarResponse {
        try await post("/profile/avatar", fields(["action": action, "image": image]))
    }

    func ratings(ids: [String] = []) async throws -> RatingsResponse {
        try await post("/ratings", ["ids": .array(ids.map(JSONValue.string))])
    }

    func recommendations(kind: BookKind, prompt: RecommendationPrompt? = nil, id: String? = nil) async throws -> RecommendationsResponse {
        try await post("/recommendations", fields(["kind": kind.rawValue, "prompt": prompt?.rawValue, "id": id]))
    }

    func coverPreview(key: Int, attempts: Int = 18) async throws -> ResourceResponse {
        let sessionRevision = revision
        for attempt in 0..<max(0, attempts) {
            guard revision == sessionRevision else { throw ClientError.sessionChanged }
            let result = try await resource("/cover/\(key)")
            if result.response.statusCode != 202 { return result }
            guard attempt + 1 < attempts else { break }
            let fallback = min(3, 0.35 * pow(2, Double(min(attempt, 4))))
            let retry = result.response.value(forHTTPHeaderField: "Retry-After")
            var delay = retry.flatMap(Double.init)
            if let retry, delay == nil {
                let formatter = DateFormatter()
                formatter.locale = Locale(identifier: "en_US_POSIX")
                formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
                delay = formatter.date(from: retry)?.timeIntervalSinceNow
            }
            let seconds = delay.flatMap { $0.isFinite ? max(0, min(60, $0)) : nil } ?? fallback
            try await Task.sleep(for: .seconds(seconds))
        }
        throw ClientError.previewTimedOut
    }

    func artwork(url: URL) async throws -> ResourceResponse {
        try await resource(endpoint(["artwork"], query: [.init(name: "url", value: url.absoluteString)]))
    }

    func search(query: String, kind: BookKind? = nil, language: String? = nil,
                catalogID: String? = nil, chapters: String? = nil, fallback: String? = nil) async throws -> SearchResponse {
        try await post("/search", fields(["q": query, "kind": kind?.rawValue, "lang": language,
                                          "catalogId": catalogID, "chapters": chapters, "fallbackLang": fallback]))
    }

    func chapterList(id: String) async throws -> ChapterNumbers {
        try await post("/chapterlist", fields(["id": id]))
    }

    func chapters(id: String, language: String? = nil, offset: Int? = nil, sourceID: String? = nil,
                  selection: String? = nil, menu: Bool? = nil) async throws -> ChaptersResponse {
        var body = fields(["id": id, "lang": language, "sourceId": sourceID, "chapters": selection])
        body["offset"] = offset.map { .integer(Int64($0)) }
        body["menu"] = menu.map(JSONValue.bool)
        return try await post("/chapters", body)
    }

    func aidokuSources() async throws -> AidokuState {
        try await post("/aidoku", ["action": .string("list")])
    }

    func aidokuIndex(_ index: String) async throws -> AidokuIndex {
        try await post("/aidoku", fields(["action": "index", "index": index]))
    }

    func connectAidoku(adapter: String, index: String, series: String? = nil) async throws -> AidokuState {
        try await post("/aidoku", fields(["action": "connect", "adapter": adapter, "index": index, "series": series]))
    }

    func aidoku(_ action: AidokuAction, id: String, username: String? = nil, password: String? = nil) async throws -> AidokuState {
        try await post("/aidoku", fields(["action": action.rawValue, "id": id, "username": username, "password": password]))
    }

    func reviewDownload(_ selection: ReleaseSelection) async throws -> DownloadReview {
        try await post("/download/review", selection.body)
    }

    func startDownload(_ selection: ReleaseSelection, reviewID: String, allowFallback: Bool = false, stream: Bool = false) async throws -> DownloadJob {
        var body = selection.body
        body["reviewId"] = .string(reviewID)
        body["allowFallback"] = .bool(allowFallback)
        body["stream"] = .bool(stream)
        return try await post("/download", body)
    }

    func jobs() async throws -> JobsResponse { try await post("/jobs", [:]) }

    /// Calls receive immediately and polls again after the interval. Transient failures retry.
    func pollJobs(every interval: Duration = .seconds(2),
                  receive: @Sendable (JobsResponse) async throws -> Void) async throws {
        let started = revision
        while revision == started {
            try Task.checkCancellation()
            let update: JobsResponse?
            do {
                update = try await jobs()
            } catch let error as URLError where error.code != .cancelled {
                update = nil
            } catch ClientError.http(let status, _) where status == 429 || (500...599).contains(status) {
                update = nil
            }
            if let update { try await receive(update) }
            try await Task.sleep(for: max(interval, .milliseconds(50)))
        }
        throw ClientError.sessionChanged
    }

    func job(id: String, action: JobAction) async throws -> Success {
        try await post("/job", fields(["id": id, "action": action.rawValue]))
    }

    func library(kind: BookKind? = nil, query: String? = nil) async throws -> LibraryResponse {
        try await post("/library", fields(["kind": kind?.rawValue, "q": query]))
    }

    func libraryCover(itemID: String) async throws -> ResourceResponse {
        try await resource(endpoint(["media", itemID, "cover"]))
    }

    func mediaRequest(itemID: String, file: Int, range: String? = nil) throws -> URLRequest {
        try resourceRequest(endpoint(["media", itemID, String(file)]), range: range)
    }

    func media(itemID: String, file: Int, range: String? = nil, ifNoneMatch: String? = nil,
               ifModifiedSince: String? = nil) async throws -> ResourceResponse {
        try await resource(endpoint(["media", itemID, String(file)]), range: range,
                           ifNoneMatch: ifNoneMatch, ifModifiedSince: ifModifiedSince)
    }

    func downloadMedia(itemID: String, file: Int, to destination: URL) async throws {
        try await downloadResource(endpoint(["media", itemID, String(file)]), to: destination)
    }

    func timeline(itemID: String, allowsCellular: Bool = true) async throws -> TimelineResponse {
        try decode(TimelineResponse.self, await resource(endpoint(["timeline", itemID]), allowsCellular: allowsCellular).data)
    }

    func readerPage(itemID: String, file: Int, page: Int, options: ReaderOptions = .init(),
                    allowsCellular: Bool = true) async throws -> ReaderPage {
        let path = endpoint(["reader", itemID, String(file), String(page)], query: options.query(image: false))
        return try decode(ReaderPage.self, await resource(path, allowsCellular: allowsCellular).data)
    }

    func readerImage(itemID: String, file: Int, page: Int, options: ReaderOptions = .init()) async throws -> ResourceResponse {
        try await resource(endpoint(["reader", itemID, String(file), String(page), "image"], query: options.query(image: true)))
    }

    func readMetadata(itemID: String) async throws -> MetadataResponse {
        try await post(endpoint(["library", itemID, "metadata"]), ["action": .string("read")])
    }

    func lookupMetadata(itemID: String, provider: String, query: String, kind: BookKind? = nil) async throws -> MetadataLookup {
        try await post(endpoint(["library", itemID, "metadata"]),
                       fields(["action": "lookup", "provider": provider, "query": query, "kind": kind?.rawValue]))
    }

    func saveMetadata(itemID: String, changes: Metadata, cover: String? = nil) async throws -> Success {
        var body = fields(["action": "save", "cover": cover])
        body["changes"] = .object(changes.mapValues(JSONValue.string))
        return try await post(endpoint(["library", itemID, "metadata"]), body)
    }

    func deleteLibraryItem(id: String) async throws -> Success {
        try await post(endpoint(["library", id, "delete"]), [:])
    }

    func saveProgress(itemID: String, position: Position) async throws -> ProgressWrite {
        try await writeProgress(itemID: itemID, position: position, reset: false)
    }

    func resetProgress(itemID: String, at: Int64? = nil) async throws -> ProgressWrite {
        try await writeProgress(itemID: itemID, position: at.map { Position(at: $0) }, reset: true)
    }

    func pullProgress(itemID: String? = nil) async throws -> ProgressPull {
        try await pullProgress(itemID: itemID, account: nil)
    }

    func syncStatus() async throws -> SyncOverview {
        try await post("/progress", ["action": .string("status")])
    }

    func connectSync(_ service: SyncService, url: String, token: String? = nil,
                     username: String? = nil, password: String? = nil) async throws -> SyncOverview {
        try await post("/progress", fields(["action": "connect", "service": service.rawValue, "url": url,
                                            "token": token, "username": username, "password": password]))
    }

    func disconnectSync(_ service: SyncService) async throws -> SyncOverview {
        try await post("/progress", fields(["action": "disconnect", "service": service.rawValue]))
    }

    func syncNow() async throws -> SyncOverview { try await post("/progress", ["action": .string("syncnow")]) }

    func trackingStatus() async throws -> TrackingOverview {
        try await post("/tracking", ["action": .string("status")])
    }

    func connectTracker(_ service: TrackerService, token: String) async throws -> TrackingOverview {
        try await post("/tracking", fields(["action": "connect", "service": service.rawValue, "token": token]))
    }

    func disconnectTracker(_ service: TrackerService) async throws -> TrackingOverview {
        try await post("/tracking", fields(["action": "disconnect", "service": service.rawValue]))
    }

    func trackerList(_ service: TrackerService) async throws -> TrackerEntries {
        try await post("/tracking", fields(["action": "list", "service": service.rawValue]))
    }

    func trackerSearch(_ service: TrackerService, query: String) async throws -> TrackerMatches {
        try await post("/tracking", fields(["action": "search", "service": service.rawValue, "query": query]))
    }

    func linkTracker(_ service: TrackerService, itemID: String, id: Int, title: String) async throws -> TrackingOverview {
        var body = fields(["action": "link", "service": service.rawValue, "item": itemID, "title": title])
        body["id"] = .integer(Int64(id))
        return try await post("/tracking", body)
    }

    func syncTracking(itemID: String, title: String, author: String? = nil, kind: BookKind? = nil,
                      file: String? = nil, files: Int? = nil, done: Double? = nil,
                      fileDone: Bool? = nil) async throws -> TrackingOverview {
        var item = fields(["id": itemID, "title": title, "author": author, "kind": kind?.rawValue, "file": file])
        item["files"] = files.map { .integer(Int64($0)) }
        item["done"] = done.map(JSONValue.number)
        item["fileDone"] = fileDone.map(JSONValue.bool)
        return try await post("/tracking", ["action": .string("sync"), "item": .object(item)])
    }

    func connections() async throws -> ConnectionsOverview { try await post("/connections", [:]) }

    func resetConnections() async throws -> Success { try await post("/connections", ["action": .string("reset")]) }

    func removeConnection(id: String) async throws -> Success {
        try await post("/connections", fields(["action": "remove", "id": id]))
    }

    func configureConnection(_ action: ConnectionAction, type: ConnectionType, id: String? = nil, key: String? = nil,
                             name: String? = nil, url: String? = nil, host: String? = nil, username: String? = nil,
                             port: Int? = nil, priority: Int? = nil, connections: Int? = nil) async throws -> Success {
        var body = fields(["action": action.rawValue, "type": type.rawValue, "id": id,
                           "key": key, "name": name, "url": url, "host": host, "username": username])
        for (field, value) in ["port": port, "priority": priority, "connections": connections] {
            body[field] = value.map { .integer(Int64($0)) }
        }
        return try await post("/connections", body)
    }
}

extension AIOBooksClient {
    func writeProgress(itemID: String, position: Position?, reset: Bool, account: String? = nil) async throws -> ProgressWrite {
        var body = fields(["action": reset ? "reset" : "save", "item": itemID])
        if let position {
            if reset { body["at"] = .integer(position.at) }
            else { body["record"] = try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(position)) }
        }
        return try await post("/progress", body, account: account)
    }

    func pullProgress(itemID: String?, account: String?) async throws -> ProgressPull {
        try await post("/progress", fields(["action": "pull", "item": itemID]), account: account)
    }
}

private func fields(_ values: [String: String?]) -> JSONObject {
    values.compactMapValues { $0.map(JSONValue.string) }
}

func endpoint(_ segments: [String], query: [URLQueryItem] = []) -> String {
    let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_~"))
    var components = URLComponents()
    components.percentEncodedPath = "/" + segments.map { $0.addingPercentEncoding(withAllowedCharacters: allowed) ?? "" }.joined(separator: "/")
    if !query.isEmpty {
        components.queryItems = query
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
    }
    return components.string ?? ""
}

public struct Registration: Decodable, Sendable {
    public let ok: Bool
    public let status: String
}

public struct ServerAccounts: Decodable, Sendable, Equatable {
    public struct Profile: Decodable, Sendable, Equatable {
        public let name: String
        public let host: Bool
        public let shared: Bool
        public let admin: Bool?
    }

    public struct Status: Decodable, Sendable, Equatable {
        public struct Space: Decodable, Sendable, Equatable {
            public let name: String?
            public let total: Int64
            public let used: Int64
            public let free: Int64
        }

        public let disks: [Space]
        public let memory: Space?
        public let load: Double?
        public let cpus: Int
        public let uptime: Int64?
    }

    public struct Request: Decodable, Sendable, Equatable {
        public let name: String
    }

    public let users: [String]
    public let me: String
    public let host: Bool?
    public let profiles: [Profile]?
    public let pending: [Request]?
    public let status: Status?
}

public extension AIOBooksClient {
    func accounts() async throws -> ServerAccounts {
        try await post("/server", ["action": .string("load")])
    }

    func addAccount(username: String, password: String) async throws -> ServerAccounts {
        try await post("/server", fields(["action": "adduser", "username": username, "password": password]))
    }

    func renameAccount(username: String, current: String) async throws -> ServerAccounts {
        let sentRevision = revision
        let result: ServerAccounts = try await post("/server", fields([
            "action": "rename", "username": username, "current": current,
        ]))
        guard revision == sentRevision else { throw ClientError.sessionChanged }
        try updateSessionIdentity(username: result.me)
        return result
    }

    func changePassword(_ password: String, current: String) async throws -> ServerAccounts {
        try await post("/server", fields(["action": "password", "password": password, "current": current]))
    }

    func decideRegistration(username: String, approve: Bool) async throws -> ServerAccounts {
        try await post("/server", fields(["action": approve ? "approve" : "reject", "username": username]))
    }

    func setAdmin(username: String, admin: Bool) async throws -> ServerAccounts {
        try await post("/server", ["action": .string("admin"), "username": .string(username), "admin": .bool(admin)])
    }

    func shareHostConnections(username: String, share: Bool) async throws -> ServerAccounts {
        try await post("/server", ["action": .string("share"), "username": .string(username), "share": .bool(share)])
    }
}
