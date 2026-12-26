import Foundation
import Synchronization

public enum ClientError: Error, Equatable, Sendable {
    case invalidServerURL
    case invalidResourceURL
    case invalidResponse
    case invalidSessionCookie
    case sessionChanged
    case unauthorized(String?)
    case http(status: Int, message: String?)
    /// The library has this title already. It can only be added as another version.
    case exists(String?)
    case previewTimedOut
    case bodyTooLarge
}

public struct ResourceResponse: Sendable {
    public let data: Data
    public let response: HTTPURLResponse
}

public struct ServerAddress: Sendable, Equatable {
    public let url: URL

    public init(_ input: String) throws {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let candidate = trimmed.contains("://") ? trimmed : "https://" + trimmed
        guard var parts = URLComponents(string: candidate),
              let scheme = parts.scheme?.lowercased(),
              let host = parts.host?.lowercased(), !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              parts.path.isEmpty || parts.path == "/",
              parts.port.map({ (1...65535).contains($0) }) ?? true,
              scheme == "https" || (scheme == "http" && Self.isLoopback(host)) else {
            throw ClientError.invalidServerURL
        }
        parts.scheme = scheme
        parts.host = host
        if parts.port == (scheme == "https" ? 443 : 80) { parts.port = nil }
        parts.path = ""
        guard let url = parts.url else { throw ClientError.invalidServerURL }
        self.url = url
    }

    private static func isLoopback(_ host: String) -> Bool {
        if ["localhost", "[::1]", "::1"].contains(host) { return true }
        let octets = host.split(separator: ".", omittingEmptySubsequences: false)
        return octets.count == 4 && octets[0] == "127"
            && octets.allSatisfy { octet in UInt8(octet).map { String($0) == octet } ?? false }
    }

    func resource(_ path: String) throws -> URL {
        guard !path.isEmpty, !path.contains("\\"),
              let target = URL(string: path, relativeTo: url)?.absoluteURL,
              let parts = URLComponents(url: target, resolvingAgainstBaseURL: false),
              parts.user == nil, parts.password == nil, parts.fragment == nil,
              parts.scheme?.lowercased() == url.scheme,
              parts.host?.lowercased() == URLComponents(url: url, resolvingAgainstBaseURL: false)?.host,
              (parts.port ?? (url.scheme == "https" ? 443 : 80)) == (url.port ?? (url.scheme == "https" ? 443 : 80))
        else { throw ClientError.invalidResourceURL }
        return target
    }
}

private final class NoRedirects: NSObject, URLSessionDownloadDelegate {
    private let report: (@Sendable (Double) -> Void)?
    private let percent = Mutex(0)

    init(report: (@Sendable (Double) -> Void)? = nil) { self.report = report }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {}

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                    totalBytesExpectedToWrite total: Int64) {
        guard let report, total > 0 else { return }
        let fraction = min(1, Double(totalBytesWritten) / Double(total))
        let current = Int(fraction * 100)
        let changed = percent.withLock { previous in
            guard current > previous else { return false }
            previous = current
            return true
        }
        if changed { report(fraction) }
    }

    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

public actor AIOBooksClient {
    public nonisolated let server: ServerAddress
    private let store: any SessionStore
    private let transport: URLSession
    private var session: StoredSession?
    private var storeKey: String
    private(set) var revision = 0
    private var authOperation = 0
    private let expiration = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
    public var expirations: AsyncStream<Void> { expiration.stream }

    public init(server: ServerAddress, store: any SessionStore = MemorySessionStore(),
                configuration: URLSessionConfiguration = .ephemeral, profile: String? = nil) throws {
        self.server = server
        self.store = store
        let origin = server.url.absoluteString
        if let profile {
            let key = Self.key(origin, profile)
            storeKey = key
            session = try store.load(origin: key)
            // Sessions saved before profiles existed are keyed by the origin alone.
            if session == nil, let old = try store.load(origin: origin), old.username == profile {
                try store.save(old, origin: key)
                try store.remove(origin: origin)
                session = old
            }
        } else {
            storeKey = origin
            session = try store.load(origin: origin)
        }
        let config = (configuration.copy() as? URLSessionConfiguration) ?? .ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.urlCredentialStorage = nil
        transport = URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
    }

    deinit { transport.invalidateAndCancel() }

    private static func key(_ origin: String, _ profileKey: String) -> String { origin + "\n" + profileKey }

    /// Identifies cached content only. Expired credentials are never sent.
    public var storedUsername: String? {
        guard let session, session.hasValidCookie, !session.username.isEmpty else { return nil }
        return session.username
    }

    public var storedProfileKey: String? {
        storedUsername.map { session?.profileKey ?? $0 }
    }

    public var username: String? {
        guard let session, session.expiresAt > Date(), session.hasValidCookie else { return nil }
        return session.username
    }

    @discardableResult
    public func login(username: String, password: String, profileKey: String? = nil) async throws -> UserSession {
        authOperation += 1
        let operation = authOperation
        let request = try makeRequest("/Users/AuthenticateByName?aio=1", body: ["Username": .string(username), "Pw": .string(password)], authenticated: false)
        let result = try await execute(request, login: true)
        guard operation == authOperation else { throw ClientError.sessionChanged }
        let user = try decode(UserSession.self, result.data)
        guard profileKey == nil || profileKey == user.profileKey else { throw ClientError.sessionChanged }
        guard let newSession = updatedSession(result.response, username: user.username, profileKey: user.profileKey, fallbackAge: 43_200) else {
            throw ClientError.invalidSessionCookie
        }
        let key = Self.key(server.url.absoluteString, user.profileKey)
        try store.save(newSession, origin: key)
        storeKey = key
        session = newSession
        revision += 1
        return user
    }

    private func updatedSession(_ response: HTTPURLResponse, username: String, profileKey: String?, fallbackAge: Int? = nil) -> StoredSession? {
        guard let raw = response.value(forHTTPHeaderField: "Set-Cookie"),
              let start = raw.range(of: #"(?:^|,\s*)sid="#, options: .regularExpression),
              !username.isEmpty else { return nil }
        let fields = raw[start.upperBound...].split(separator: ";", omittingEmptySubsequences: false)
        guard let cookie = fields.first else { return nil }
        let age = fields.dropFirst().map { $0.trimmingCharacters(in: .whitespaces) }
            .first { $0.lowercased().hasPrefix("max-age=") }.flatMap { Int($0.dropFirst(8)) } ?? fallbackAge
        guard let age, age > 0 else { return nil }
        let result = StoredSession(sid: String(cookie), username: username,
                                   expiresAt: Date().addingTimeInterval(TimeInterval(min(400 * 86_400, age))),
                                   profileKey: profileKey)
        return result.hasValidCookie ? result : nil
    }

    public func validateSession() async throws -> UserSession {
        let sentRevision = revision
        let sentSession = session
        let user: UserSession = try await post("/session", [:])
        guard revision == sentRevision, let sentSession,
              (sentSession.profileKey ?? sentSession.username) == user.profileKey else {
            throw ClientError.sessionChanged
        }
        try updateSessionIdentity(username: user.username, profileKey: user.profileKey)
        return user
    }

    func updateSessionIdentity(username: String, profileKey: String? = nil) throws {
        guard let previous = session, !username.isEmpty else { throw ClientError.sessionChanged }
        let stable = profileKey ?? previous.profileKey ?? previous.username
        let updated = StoredSession(sid: previous.sid, username: username, expiresAt: previous.expiresAt,
                                    profileKey: stable)
        let key = Self.key(server.url.absoluteString, stable)
        guard previous != updated || key != storeKey else { return }
        guard try store.load(origin: storeKey) == previous else { throw ClientError.sessionChanged }
        try store.save(updated, origin: key)
        if key != storeKey { try store.remove(origin: storeKey) }
        storeKey = key
        session = updated
    }

    public func register(username: String, password: String) async throws -> Registration {
        let request = try makeRequest("/register", body: ["username": .string(username), "password": .string(password)],
                                      authenticated: false)
        return try decode(Registration.self, await execute(request, login: true).data)
    }

    public func logout() async throws {
        authOperation += 1
        var request = try makeRequest("/logout", body: [:])
        request.timeoutInterval = 10
        try invalidateSession()
        _ = try await execute(request, login: true)
    }

    /// Builds a same-origin GET with the current cookie, for consumers such as a media loader.
    public func resourceRequest(_ path: String, range: String? = nil,
                                ifNoneMatch: String? = nil, ifModifiedSince: String? = nil,
                                allowsCellular: Bool = true) throws -> URLRequest {
        var request = try makeRequest(path)
        request.allowsCellularAccess = allowsCellular
        request.setValue(range, forHTTPHeaderField: "Range")
        request.setValue(ifNoneMatch, forHTTPHeaderField: "If-None-Match")
        request.setValue(ifModifiedSince, forHTTPHeaderField: "If-Modified-Since")
        return request
    }

    public func resource(_ path: String, range: String? = nil,
                         ifNoneMatch: String? = nil, ifModifiedSince: String? = nil,
                         allowsCellular: Bool = true) async throws -> ResourceResponse {
        try await execute(resourceRequest(path, range: range, ifNoneMatch: ifNoneMatch,
                                          ifModifiedSince: ifModifiedSince, allowsCellular: allowsCellular))
    }

    /// Writes a resource to a caller-supplied destination without buffering the file in memory.
    @discardableResult
    public func downloadResource(_ path: String, to destination: URL, allowsCellular: Bool = true,
                                 progress: (@Sendable (Double) -> Void)? = nil) async throws -> HTTPURLResponse {
        let request = try resourceRequest(path, allowsCellular: allowsCellular)
        let sentRevision = revision
        let (temporary, response) = try await transport.download(for: request, delegate: NoRedirects(report: progress))
        defer { try? FileManager.default.removeItem(at: temporary) }
        guard let http = response as? HTTPURLResponse else { throw ClientError.invalidResponse }
        try validate(http, data: nil, sentRevision: sentRevision, login: false)
        try FileManager.default.moveItem(at: temporary, to: destination)
        return http
    }

    func post<Response: Decodable>(_ path: String, _ body: JSONObject, account: String? = nil) async throws -> Response {
        if let account, (username == nil || storedProfileKey != account) {
            if username == nil { throw ClientError.unauthorized(nil) }
            throw ClientError.sessionChanged
        }
        let result = try await execute(makeRequest(path, body: body))
        return try decode(Response.self, result.data)
    }

    public func addTorrentFile(_ data: Data) async throws {
    guard data.count <= 32 << 20 else { throw ClientError.bodyTooLarge }
    var request = try makeRequest("/seed/upload")
    let boundary = UUID().uuidString
    var body = Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"torrent\"; filename=\"upload.torrent\"\r\nContent-Type: application/x-bittorrent\r\n\r\n".utf8)
    body.append(data)
    body.append(Data("\r\n--\(boundary)--\r\n".utf8))
    request.httpMethod = "POST"
    request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
    request.httpBody = body
    _ = try await execute(request)
  }

  func decode<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T {
        do { return try JSONDecoder().decode(type, from: data) }
        catch { throw ClientError.invalidResponse }
    }

    private func makeRequest(_ path: String, body: JSONObject? = nil, authenticated: Bool = true) throws -> URLRequest {
        var request = URLRequest(url: try server.resource(path), timeoutInterval: 180)
        request.httpShouldHandleCookies = false
        if authenticated, username != nil, let session {
            request.setValue("sid=" + session.sid, forHTTPHeaderField: "Cookie")
        }
        if let body {
            let data = try JSONEncoder().encode(body)
            guard data.count <= 65_536 else { throw ClientError.bodyTooLarge }
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = data
        }
        return request
    }

    private func execute(_ request: URLRequest, login: Bool = false) async throws -> ResourceResponse {
        let sentRevision = revision
        let (data, response) = try await transport.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw ClientError.invalidResponse }
        try validate(http, data: data, sentRevision: sentRevision, login: login)
        if !login, let previous = session, let renewed = updatedSession(http, username: previous.username, profileKey: previous.profileKey),
           (try? store.load(origin: storeKey)) == previous {
            try store.save(renewed, origin: storeKey)
            session = renewed
        }
        return ResourceResponse(data: data, response: http)
    }

    func downloadFiles(_ paths: [URL: String], using downloader: any OfflineFileDownloader, allowsCellular: Bool,
                       progress: @escaping @Sendable (Double) -> Void) async throws {
        let sentRevision = revision
        let requests = try paths.mapValues { try resourceRequest($0, allowsCellular: allowsCellular) }
        do {
            try await downloader.download(requests, progress: progress)
        } catch ClientError.unauthorized {
            try Task.checkCancellation()
            guard revision == sentRevision else { throw ClientError.sessionChanged }
            expireSession()
            throw ClientError.unauthorized(nil)
        }
        guard revision == sentRevision else { throw ClientError.sessionChanged }
    }

    private func expireSession() {
        guard session != nil else { return }
        try? invalidateSession()
        expiration.continuation.yield(())
    }

    private func invalidateSession() throws {
        let previous = session
        session = nil
        revision += 1
        // Another client may already have signed in at this origin.
        if let previous, try store.load(origin: storeKey) == previous {
            try store.remove(origin: storeKey)
        }
    }

    private func validate(_ response: HTTPURLResponse, data: Data?, sentRevision: Int, login: Bool) throws {
        if !login, revision != sentRevision { throw ClientError.sessionChanged }
        let status = response.statusCode
        if (200..<300).contains(status) || status == 304 { return }
        let body = data.flatMap { try? JSONDecoder().decode(ErrorBody.self, from: $0) }
        let message = body?.error
        if status == 401 {
            if !login { expireSession() }
            throw ClientError.unauthorized(message)
        }
        if status == 409, body?.exists == true { throw ClientError.exists(message) }
        throw ClientError.http(status: status, message: message)
    }

    private struct ErrorBody: Decodable {
        let error: String?
        let exists: Bool?
    }
}
