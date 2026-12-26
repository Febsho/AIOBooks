import Foundation
import Synchronization
import Testing
@testable import AIOBooksKit

@Test func serverAddressAndSparseModels() throws {
    #expect(try ServerAddress(" Books.Example:443/ ").url.absoluteString == "https://books.example")
    #expect(try ServerAddress("http://[::1]:8598").url.port == 8598)
    #expect(try ServerAddress("http://127.0.0.1:8598").url.port == 8598)
    for invalid in ["http://example.org", "http://localhost.example", "https://user@localhost", "https://host/path"] {
        #expect(throws: ClientError.invalidServerURL) { try ServerAddress(invalid) }
    }
    let decoder = JSONDecoder()
    let book = try decoder.decode(Book.self, from: Data(#"{"id":"abc","kind":"new-kind","year":2024,"future":true}"#.utf8))
    #expect(book.title.isEmpty)
    #expect(book.kind.rawValue == "new-kind")
    #expect(book.year == .integer(2024))
    let search = try decoder.decode(SearchResponse.self, from: Data(#"{"results":[{"orbit":3},{"id":"opaque"}]}"#.utf8))
    guard case .library(let orbit) = search.results.first,
          case .release(let release) = search.results.last else { Issue.record("Wrong search result variants"); return }
    #expect(orbit.orbit == 3)
    #expect(release.id == "opaque")
    let chapterRows = try decoder.decode(ChaptersResponse.self, from: Data(#"{"rows":[{"chapterNumber":"2.5"},{"id":"ticket","pages":5}]}"#.utf8))
    guard case .menu(let menu) = chapterRows.rows.first,
          case .chapter(let chapter) = chapterRows.rows.last else { Issue.record("Wrong chapter variants"); return }
    #expect(menu.chapterNumber == "2.5")
    #expect(chapter.pages == 5)
}

@Test func playbackAndReaderPositions() throws {
    let tracks = [AudioTrack(duration: 100, chapters: [.init(start: 30, title: "Chapter 2 - The_signal.mp3")]),
                  AudioTrack(duration: 80)]
    var player = PlayerState(fileCount: 2, tracks: tracks)
    let timeline = try #require(player.timeline)
    #expect(timeline.offsets == [0, 100])
    #expect(timeline.chapterTitle(at: 1, bookTitle: "Book") == "Chapter 2 · The signal")
    #expect(player.seek(from: .init(file: 0, seconds: 95), by: 15, trackDuration: 100) == .init(file: 1, seconds: 10))
    #expect(player.progress(at: .init(file: 1, seconds: 10), trackDuration: 80).left == 70)
    #expect(player.scrub(section: 1, seconds: 100)?.seconds == 99.7)
    player.setSpeed(1.75)
    #expect(player.speed == 1.75)
    player.setSleepTimer(.endOfTrack)
    #expect(player.trackEnded(file: 0) == .pause)
    #expect(player.trackEnded(file: 0) == .advance(.init(file: 1, seconds: 0)))
    let now = Date()
    player.setSleepTimer(.deadline(now))
    let expired = player.timerExpired(at: now)
    #expect(expired)
    #expect(player.sleepTimer == .off)
    let fallback = PlayerState(fileCount: 2, tracks: [tracks[0], nil])
    #expect(fallback.timeline == nil)
    #expect(fallback.progress(at: .init(file: 1, seconds: 40), trackDuration: 80).done == 0.75)

    let mark = ReaderProgress.position(file: 1, files: 2, page: 9, count: 20)
    #expect(mark.done == 0.75)
    #expect(ReaderProgress.resumePage(mark, file: 1, files: 2, count: 40) == 19)
    #expect(ReaderProgress.resumeFile(Position(done: 0.75), files: 2) == 1)
}

@Test func webActivityRulesAndReports() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(secondsFromGMT: 0))
    let monday = try #require(calendar.date(from: .init(year: 2026, month: 1, day: 5, hour: 10)))
    let tuesday = monday.addingTimeInterval(86_400)
    let wednesday = tuesday.addingTimeInterval(86_400)
    let audio = LibraryItem(id: "audio", title: "Audio", author: "A", kind: .audio)
    let reader = LibraryItem(id: "book", title: "Book", author: "A", kind: .ebook)
    var history = ActivityHistory()
    var clock = ActivityClock(at: monday)
    clock.viewedPages(2, of: reader, into: &history, at: monday, calendar: calendar)
    clock.tick(playing: audio, reading: reader, into: &history,
               at: monday.addingTimeInterval(5), calendar: calendar)
    clock.tick(playing: audio, seeking: true, reading: reader, into: &history,
               at: monday.addingTimeInterval(300), calendar: calendar)
    history.record(audio, seconds: 10, at: tuesday, calendar: calendar)
    let report = history.report(range: .week, library: [audio, reader], positions: ["book": Position(done: 0.95)],
                                at: wednesday, calendar: calendar)
    #expect(report.streak == .init(current: 2, best: 2))
    #expect(report.totals.listening == 15)
    #expect(report.totals.reading == 5)
    #expect(report.totals.pages == 2)
    #expect(report.totals.activeDays == 2)
    #expect(report.finishedTitles == 1)
    #expect(report.secondsByWeekday.prefix(2) == [10, 10])
    #expect(report.secondsByHour[10] == 20)
    #expect(report.topAuthors.first?.seconds == 20)
    #expect(history.history(calendar: calendar).first?.rows.first?.id == audio.id)
    let roundTrip = try JSONDecoder().decode(ActivityHistory.self, from: JSONEncoder().encode(history))
    #expect(roundTrip.days == history.days)
}

private final class StubProtocol: URLProtocol, @unchecked Sendable {
    struct Result: Sendable {
        let status: Int
        var headers: [String: String] = [:]
        var body = ""
    }

    typealias Handler = @Sendable (URLRequest) throws -> Result
    private static let handlers = Mutex<[String: Handler]>([:])

    static func register(_ host: String, handler: @escaping Handler) {
        handlers.withLock { $0[host] = handler }
    }

    static func unregister(_ host: String) {
        handlers.withLock { _ = $0.removeValue(forKey: host) }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let host = url.host,
              let handler = Self.handlers.withLock({ $0[host] }) else {
            client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
            return
        }
        do {
            let result = try handler(request)
            let response = try #require(HTTPURLResponse(url: url, statusCode: result.status,
                                                        httpVersion: nil, headerFields: result.headers))
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(result.body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

private func stubClient(host: String, store: any SessionStore = MemorySessionStore()) throws -> AIOBooksClient {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [StubProtocol.self]
    return try AIOBooksClient(server: ServerAddress(host), store: store, configuration: config)
}

@Test func previewRetryAndSessionExpiry() async throws {
    let host = "preview.example"
    let count = Mutex(0)
    let store = MemorySessionStore()
    StubProtocol.register(host) { request in
        if request.url?.path == "/Users/AuthenticateByName" {
            #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
            #expect(request.url?.query == "aio=1")
            let body = try stubBody(request)
            #expect(body == ["Username": .string("tester"), "Pw": .string("example")])
            return .init(status: 200, headers: ["Set-Cookie": "sid=opaque; Secure; HttpOnly; Max-Age=43200"],
                         body: #"{"username":"tester"}"#)
        }
        #expect(request.value(forHTTPHeaderField: "Cookie") == "sid=opaque")
        if request.url?.path == "/cover/1" {
            let next = count.withLock { $0 += 1; return $0 }
            return next == 1 ? .init(status: 202, headers: ["Retry-After": "0"]) : .init(status: 200, body: "image")
        }
        return .init(status: 401, body: "<html>expired</html>")
    }
    defer { StubProtocol.unregister(host) }
    let client = try stubClient(host: host, store: store)
    try await client.login(username: "tester", password: "example")
    let cover = try await client.coverPreview(key: 1)
    #expect(cover.data == Data("image".utf8))
    #expect(count.withLock { $0 } == 2)
    await #expect(throws: ClientError.invalidResourceURL) { try await client.resource("https://elsewhere.example/media") }
    await #expect(throws: ClientError.unauthorized(nil)) { try await client.media(itemID: "book", file: 0) }
    #expect(await client.username == nil)
    #expect(store.load(origin: "https://preview.example") == nil)
}

@Test func progressRetainsOfflineWritesAndResolvesConflict() async throws {
    let host = "progress.example"
    let store = MemorySessionStore()
    store.save(.init(sid: "test", username: "tester", expiresAt: .distantFuture), origin: "https://" + host)
    let fail = Mutex(true)
    let id = String(repeating: "a", count: 32)
    StubProtocol.register(host) { request in
        #expect(request.url?.path == "/progress")
        if fail.withLock({ $0 }) { throw URLError(.notConnectedToInternet) }
        return .init(status: 200, body: #"{"ok":true,"newer":{"at":100,"done":0.8,"file":0,"value":80}}"#)
    }
    defer { StubProtocol.unregister(host) }
    let client = try stubClient(host: host, store: store)
    let sync = try ProgressSync(client: client, account: "tester")
    try await sync.save(itemID: id, kind: .audio, position: .init(at: 10, done: 0.1, value: 10))
    await #expect(throws: URLError.self) { try await sync.flush() }
    #expect(await sync.snapshot.pending[id]?.value == 10)
    try await sync.save(itemID: id, kind: .audio, position: .init(at: 20, done: 0.2, value: 20))
    fail.withLock { $0 = false }
    try await sync.flush()
    #expect(await sync.snapshot.pending.isEmpty)
    #expect(await sync.position(for: id)?.value == 80)
    try await sync.reset(itemID: id)
    #expect(await sync.position(for: id) == nil)
    #expect(await sync.snapshot.pending[id]?.reset == true)
}

@Test func jobPollRecoversAfterTemporaryFailure() async throws {
    enum Stop: Error { case received }
    let host = "jobs.example"
    let count = Mutex(0)
    StubProtocol.register(host) { request in
        #expect(request.url?.path == "/jobs")
        let attempt = count.withLock { $0 += 1; return $0 }
        if attempt == 1 { return .init(status: 503) }
        return .init(status: 200, body: #"{"jobs":[{"id":"job","active":true}]}"#)
    }
    defer { StubProtocol.unregister(host) }
    let client = try stubClient(host: host)
    await #expect(throws: Stop.received) {
        try await client.pollJobs(every: .milliseconds(50)) { update in
            #expect(update.jobs.first?.id == "job")
            throw Stop.received
        }
    }
    #expect(count.withLock { $0 } == 2)
}

@Test func playbackAndReaderFeedTheSameHistoryAndProgress() async throws {
    let audio = LibraryItem(id: String(repeating: "a", count: 32), title: "Audio", kind: .audio)
    let book = LibraryItem(id: String(repeating: "b", count: 32), title: "Book", kind: .comic)
    let now = Date()
    let client = try stubClient(host: "local.example")
    let sync = try ProgressSync(client: client, account: "test")
    let state = PlayerState(fileCount: 2, tracks: [AudioTrack(duration: 1000), AudioTrack(duration: 1000)])
    for time in [899.5, 900] {
        let mark = state.progress(at: .init(file: 1, seconds: time), trackDuration: 1000)
        let saved = try await sync.save(itemID: audio.id, kind: .audio, position: mark, at: now)
        #expect(saved)
    }
    let spread = ReaderProgress.position(file: 1, files: 2, page: 16, count: 20, viewed: 2)
    try await sync.save(itemID: book.id, kind: .comic, position: spread, at: now)
    let positions = await sync.snapshot.positions
    #expect(state.resume(positions[audio.id]).seconds == 900)
    #expect(positions[audio.id]?.left == 100)
    let page = try #require(positions[book.id])
    #expect(ReaderProgress.resumePage(page, file: 1, files: 2, count: 20) == 16)
    #expect(ReaderProgress.resumePage(page, file: 1, files: 2, count: 40) == 35)

    var history = ActivityHistory()
    var clock = ActivityClock(at: now)
    clock.audioPaused(audio, ready: true, into: &history, at: now.addingTimeInterval(8))
    clock.viewedPages(2, of: book, into: &history, at: now.addingTimeInterval(8))
    clock.tick(reading: book, readerVisible: false, into: &history, at: now.addingTimeInterval(68))
    clock.tick(reading: book, into: &history, at: now.addingTimeInterval(73))
    let end = now.addingTimeInterval(73)
    let report = history.report(range: .week, library: [audio, book], positions: positions, at: end)
    #expect(report.totals.listening == 5)
    #expect(report.totals.reading == 5)
    #expect(report.totals.pages == 2)
    #expect(report.finishedTitles == 2)
    #expect(history.history().first?.rows.first?.id == book.id)
    try await sync.reset(itemID: book.id)
    let afterReset = history.report(library: [audio, book], positions: await sync.snapshot.positions, at: end)
    #expect(afterReset.finishedTitles == 1)
    #expect(afterReset.titlesOpened == 2)
}

@Test func stalePullDoesNotReplaceNewerLocalEdit() async throws {
    let host = "stale.example"
    let store = MemorySessionStore()
    let id = String(repeating: "a", count: 32)
    store.save(.init(sid: "test", username: "tester", expiresAt: .distantFuture), origin: "https://" + host)
    let requestNumber = Mutex(0)
    StubProtocol.register(host) { _ in
        let n = requestNumber.withLock { $0 += 1; return $0 }
        if n == 1 { return .init(status: 200, body: #"{"ok":true,"newer":null}"#) }
        return .init(status: 200, body: #"{"items":{"\#(id)":{"at":5,"done":0.1,"value":10}},"now":100}"#)
    }
    defer { StubProtocol.unregister(host) }
    let sync = try ProgressSync(client: stubClient(host: host, store: store), account: "tester")
    try await sync.save(itemID: id, kind: .audio, position: Position(at: 20, done: 0.6, value: 60))
    try await sync.synchronize()
    #expect(await sync.position(for: id)?.value == 60)
    #expect(await sync.snapshot.pending[id]?.at == 20)
}

@Test func staleClientCannotEraseReplacementSession() async throws {
    let host = "session.example"
    let origin = "https://" + host
    let store = MemorySessionStore()
    store.save(.init(sid: "old", username: "one", expiresAt: .distantFuture), origin: origin)
    let old = try stubClient(host: host, store: store)
    let replacement = StoredSession(sid: "new", username: "two", expiresAt: .distantFuture)
    store.save(replacement, origin: origin)
    StubProtocol.register(host) { _ in .init(status: 401) }
    defer { StubProtocol.unregister(host) }
    await #expect(throws: ClientError.unauthorized(nil)) { try await old.validateSession() }
    #expect(store.load(origin: origin) == replacement)
    #expect(await old.username == nil)
}

@Test func closedWriterCannotOverwriteReopenedProgress() async throws {
    let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: url) }
    let store = FileProgressStore(url: url)
    let id = String(repeating: "b", count: 32)
    let client = try stubClient(host: "reopen.example")
    let first = try ProgressSync(client: client, account: "test", store: store)
    try await first.save(itemID: id, kind: .comic, position: .init(value: 2))
    await first.close()
    let second = try ProgressSync(client: client, account: "test", store: store)
    try await second.reset(itemID: id)
    await #expect(throws: ClientError.sessionChanged) {
        try await first.save(itemID: id, kind: .comic, position: .init(value: 3))
    }
    #expect(try store.load().pending[id]?.reset == true)
}

@Test func sparseTrackerNamesDoNotDiscardTheList() throws {
    let data = Data(#"{"entries":[{"id":7,"title":null,"names":[null,"Alternate"],"authors":[null]}]}"#.utf8)
    let entries = try JSONDecoder().decode(TrackerEntries.self, from: data).entries
    #expect(entries.first?.names == ["Alternate"])
    #expect(entries.first?.authors.isEmpty == true)
}

@Test func offlinePagesResumeAndPublishAtomically() async throws {
    let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let account = root.appending(path: "a")
    var library = try OfflineLibrary(account: account)
    let item = LibraryItem(id: "book", kind: .ebook, files: [.init(name: "a.epub"), .init(name: "b.epub")])
    try library.update([item])
    let pending = try library.prepare(item, options: .init(width: 1200, layout: "360x780x20"))
    let host = "offline.example"
    let paths = Mutex<[String]>([])
    StubProtocol.register(host) { request in
        let url = try #require(request.url)
        #expect(url.query?.contains("layout=360x780x20") == true)
        let attempt = paths.withLock { $0.append(url.path); return $0.count }
        if attempt == 3 { throw URLError(.notConnectedToInternet) }
        return .init(status: 200, body: #"{"count":2,"text":"\#(url.path)"}"#)
    }
    defer { StubProtocol.unregister(host) }
    let client = try stubClient(host: host)
    await #expect(throws: URLError.self) { try await pending.transfer(client: client) { _ in } }
    library = try OfflineLibrary(account: account)
    #expect(library.items == [item])
    #expect(library.titles[item.id]?.complete == false)
    #expect(try OfflineLibrary(account: root.appending(path: "b")).titles.isEmpty)
    let resumed = try library.prepare(item, options: .init(width: 800))
    #expect(resumed.options.width == 1200)
    let result = try await resumed.transfer(client: client) { _ in }
    #expect(paths.withLock { $0.count } == 5)
    #expect(try OfflineLibrary(account: account).titles[item.id]?.complete == false)
    try library.publish(result)
    let local = try #require(try OfflineLibrary(account: account).titles[item.id])
    #expect(local.complete)
    #expect(try await local.page(file: 1, page: 1).text == "/reader/book/1/1")
    try library.update([])
    #expect(try OfflineLibrary(account: account).titles.isEmpty)
    #expect(throws: CancellationError.self) { try library.publish(result) }
}

@Test func offlineAudioFilesAndTimeline() async throws {
    let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    var library = try OfflineLibrary(account: root)
    let item = LibraryItem(id: "audio", kind: .audio, files: [.init(ext: ".mp3"), .init(ext: "m4b")])
    let host = "audio-cache.example"
    StubProtocol.register(host) { request in
        let path = try #require(request.url?.path)
        if path == "/timeline/audio" {
            return .init(status: 200, body: #"{"tracks":[{"duration":10},null]}"#)
        }
        return .init(status: 200, body: path)
    }
    defer { StubProtocol.unregister(host) }
    let pending = try library.prepare(item, options: .init())
    #expect(pending.audio(0) == nil)
    let client = try stubClient(host: host)
    try library.publish(await pending.transfer(client: client) { _ in })
    let restored = try #require(try OfflineLibrary(account: root).titles[item.id])
    #expect(try restored.timeline().tracks.first??.duration == 10)
    for index in 0...1 {
        let path = try #require(restored.audio(index))
        #expect(try String(contentsOf: path, encoding: .utf8) == "/media/audio/\(index)")
    }
    try library.remove(item.id)
    #expect(try OfflineLibrary(account: root).titles.isEmpty)
}

@Test func offlineIdentitySurvivesOnlyConnectivityFailure() async throws {
    let host = "offline-identity.example"
    let store = MemorySessionStore()
    store.save(.init(sid: "expired", username: "reader", expiresAt: .distantPast), origin: "https://" + host)
    let client = try stubClient(host: host, store: store)
    StubProtocol.register(host) { request in
        #expect(request.value(forHTTPHeaderField: "Cookie") == nil)
        throw URLError(.notConnectedToInternet)
    }
    defer { StubProtocol.unregister(host) }
    do {
        _ = try await client.validateSession()
        Issue.record("Expected an offline error")
    } catch let error as URLError { #expect(error.isConnectivityFailure) }
    #expect(await client.storedUsername == "reader")
    #expect(!URLError(.serverCertificateUntrusted).isConnectivityFailure)
    StubProtocol.register(host) { _ in .init(status: 401) }
    await #expect(throws: ClientError.unauthorized(nil)) { try await client.validateSession() }
    #expect(await client.storedUsername == nil)
}

@Test func offlineCancellationAndOriginalFileFallback() async throws {
    let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    var library = try OfflineLibrary(account: root)
    let item = LibraryItem(id: "comic", kind: .comic, files: [.init(name: "one.CBR"), .init(ext: "cbz")])
    let host = "cancel.example"
    StubProtocol.register(host) { request in
        if request.url?.path == "/media/comic/0" { return .init(status: 200, body: "original") }
        #expect(request.url?.path == "/reader/comic/1/0")
        return .init(status: 200, body: #"{"count":1,"image":"data:image/png;base64,YQ=="}"#)
    }
    defer { StubProtocol.unregister(host) }
    let client = try stubClient(host: host)
    let pending = try library.prepare(item, options: .init())
    let transfer = Task {
        try await pending.transfer(client: client) { fraction in
            if fraction >= 0.5 { withUnsafeCurrentTask { $0?.cancel() } }
        }
    }
    await #expect(throws: CancellationError.self) { try await transfer.value }
    #expect(try OfflineLibrary(account: root).titles[item.id]?.complete == false)
    try library.remove(item.id)
    let retry = try library.prepare(item, options: .init())
    #expect(retry.identity != pending.identity)
    try library.publish(await retry.transfer(client: client) { _ in })
    let title = try #require(library.titles[item.id])
    let file = try #require(title.original(0))
    #expect(try String(contentsOf: file, encoding: .utf8) == "original")
    #expect(try await title.page(file: 1, page: 0).inlineImage == Data("a".utf8))
    #expect(title.original(1) == nil)
}

@Test func offlineFileSurvivesRelocationAndValidatesBeforeInstall() throws {
    let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
    let manager = FileManager.default
    defer { try? manager.removeItem(at: root) }
    let old = root.appending(path: "old")
    let current = root.appending(path: "new")
    let path = "account/offline/\(UUID().uuidString)/file-0.mp3"
    let task = try OfflineFile(destination: old.appending(path: path), root: old)
    #expect(task.path == path)
    let file = try OfflineFile(path: task.path, root: current)
    #expect(file.url.path == current.appending(path: path).path)
    #expect(throws: ClientError.invalidResourceURL) { try OfflineFile(path: "../" + path, root: current) }
    #expect(throws: ClientError.invalidResourceURL) { try OfflineFile(destination: file.url, root: old) }

    let directory = file.url.deletingLastPathComponent()
    try manager.createDirectory(at: directory, withIntermediateDirectories: true)
    let temporary = root.appending(path: "part")
    let original = try #require(URL(string: "https://books.example/media/id/0"))
    func install(_ status: Int, final: URL? = nil) throws {
        let response = HTTPURLResponse(url: final ?? original, statusCode: status, httpVersion: nil, headerFields: nil)
        try file.install(temporary, original: original, response: response)
    }
    try Data().write(to: temporary)
    #expect(throws: ClientError.invalidResponse) { try install(200) }
    let bytes = Data("track".utf8)
    try bytes.write(to: temporary)
    #expect(throws: ClientError.unauthorized(nil)) { try install(401) }
    #expect(throws: ClientError.http(status: 206, message: nil)) { try install(206) }
    #expect(throws: ClientError.invalidResourceURL) {
        try install(200, final: URL(string: "https://books.example:8443/media/id/0"))
    }
    try install(200)
    #expect(try Data(contentsOf: file.url) == bytes)
    #expect(!manager.fileExists(atPath: temporary.path))
    try manager.removeItem(at: directory)
    try bytes.write(to: temporary)
    try install(200)
    #expect(!manager.fileExists(atPath: directory.path))
}

@Test func offlineFileBatchUsesSessionAndExpiresOnUnauthorized() async throws {
    struct RejectingDownloader: OfflineFileDownloader {
        let allowsCellular: Bool
        func download(_ files: [URL: URLRequest], progress: @escaping @Sendable (Double) -> Void) async throws {
            #expect(Set(files.values.compactMap { $0.url?.path }) == ["/media/book/0", "/media/book/2"])
            #expect(files.values.allSatisfy { $0.value(forHTTPHeaderField: "Cookie") == "sid=reader" })
            #expect(files.values.allSatisfy { $0.allowsCellularAccess == allowsCellular })
            throw ClientError.unauthorized(nil)
        }
    }

    let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    var library = try OfflineLibrary(account: root)
    let item = LibraryItem(id: "book", kind: .ebook,
                           files: [.init(name: "a.azw"), .init(name: "b.epub"), .init(name: "c.azw3")])
    let title = try library.prepare(item, options: .init())
    let store = MemorySessionStore()
    let host = "batch.example"
    store.save(.init(sid: "reader", username: "reader", expiresAt: .distantFuture), origin: "https://" + host)
    let client = try stubClient(host: host, store: store)
    await #expect(throws: ClientError.unauthorized(nil)) {
        try await title.transfer(client: client, downloader: RejectingDownloader(allowsCellular: false),
                                 allowsCellular: false) { _ in }
    }
    #expect(await client.storedUsername == nil)
    #expect(library.titles[item.id]?.complete == false)
}

@Test func savedFeatureAbsenceKeepsSessionAndLegacyCatalogUsable() async throws {
    let host = "legacy-saved.example"
    let store = MemorySessionStore()
    store.save(.init(sid: "reader", username: "reader", expiresAt: .distantFuture), origin: "https://" + host)
    let client = try stubClient(host: host, store: store)
    StubProtocol.register(host) { request in
        if request.url?.path == "/saved" { return .init(status: 404, body: "") }
        #expect(request.url?.path == "/catalog")
        #expect(request.value(forHTTPHeaderField: "Cookie") == "sid=reader")
        return .init(status: 200, body: #"{"groups":[{"title":"Popular","items":[{"id":"a","kind":"audio","title":"A title"}]}]}"#)
    }
    defer { StubProtocol.unregister(host) }
    await #expect(throws: ClientError.http(status: 404, message: nil)) {
        try await client.saved(account: "reader")
    }
    let catalog = try await client.catalog(kind: .audio)
    let book = try #require(catalog.groups.first?.items.first)
    #expect(book.shortTitle == "A title")
    #expect(book.lang.isEmpty)
    #expect(book.genres.isEmpty)
    #expect(await client.storedUsername == "reader")
}

@Test func completionThresholdSurvivesProgressDeduplication() async throws {
    let client = try stubClient(host: "completion-progress.example")
    let store = try ProgressSync(client: client, account: "reader")
    let id = String(repeating: "a", count: 32)
    let before = Position(done: 0.9798, value: 30)
    let after = Position(done: 0.98, value: 30.1)
    #expect(try await store.save(itemID: id, kind: .audio, position: before))
    #expect(try await store.save(itemID: id, kind: .audio, position: after))
    #expect(await store.position(for: id)?.done == 0.98)
}

@Test func yearlyGoalCountsOnlyTheCurrentCalendarYear() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(secondsFromGMT: 3600))
    let start = try #require(calendar.date(from: DateComponents(year: 2026)))
    let end = try #require(calendar.date(from: DateComponents(year: 2027)))
    let stamps = [start.addingTimeInterval(-1), start, end].map { Int64($0.timeIntervalSince1970 * 1000) }
    let entries = stamps.enumerated().map { index, at in
        #"{"key":"book\#(index)","title":"Title","author":"Author","kind":"ebook","at":\#(at)}"#
    }.joined(separator: ",")
    let json = #"{"wishlist":[],"authors":[],"hidden":[],"yearGoal":1,"finished":[\#(entries)]}"#
    let saved = try JSONDecoder().decode(SavedState.self, from: Data(json.utf8))
    #expect(saved.finishedThisYear(at: start, calendar: calendar) == 1)
    #expect(saved.finishedThisYear(at: end, calendar: calendar) == 1)
}

private func stubBody(_ request: URLRequest) throws -> JSONObject? {
    if let data = request.httpBody { return try JSONDecoder().decode(JSONObject.self, from: data) }
    guard let stream = request.httpBodyStream else { return nil }
    stream.open()
    defer { stream.close() }
    var data = Data()
    var buffer = [UInt8](repeating: 0, count: 4096)
    while stream.hasBytesAvailable {
        let count = stream.read(&buffer, maxLength: 4096)
        if count <= 0 { break }
        data.append(contentsOf: buffer.prefix(count))
    }
    return data.isEmpty ? nil : try JSONDecoder().decode(JSONObject.self, from: data)
}

@Test func v13ReaderAuthorAndPreferenceEndpointsUseTheSharedWireFormat() async throws {
    let host = "v13.example"
    let store = MemorySessionStore()
    let origin = "https://" + host
    store.save(.init(sid: "fixture", username: "test", expiresAt: .distantFuture), origin: origin)
    StubProtocol.register(host) { request in
        let url = try #require(request.url)
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        switch url.path {
        case "/preferences":
            #expect(request.httpMethod == "POST")
            #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
            if let body = try stubBody(request) {
                #expect(body["since"] == .integer(3))
                #expect(body["changes"] == .object(["goal": .object(["at": .integer(42), "value": .object(["minutes": .integer(45)])])]))
            }
            return .init(status: 200, body: #"{"rev":4,"values":{"goal":{"at":42,"value":{"minutes":45}}}}"#)
        case "/author":
            #expect(request.httpMethod == "POST")
            if let body = try stubBody(request) {
                #expect(body["name"] == .string("A. Writer"))
                #expect(body["lang"] == .string("de"))
            }
            return .init(status: 200, body: #"{"name":"A. Writer","books":[{"id":"one","kind":"audio","title":"Story","released":"2025-01-03","votes":500,"series":"Stories","number":2.5,"rating":{"value":4.5}}]}"#)
        case "/reader/book/1/search":
            #expect(query.contains(.init(name: "q", value: "A+B")))
            #expect(query.contains(.init(name: "layout", value: "320x600x17")))
            return .init(status: 200, body: #"{"hits":[{"page":3,"before":"See ","match":"A+B","after":" again"}],"more":true}"#)
        case "/reader/book/1/contents":
            #expect(query.contains(.init(name: "layout", value: "320x600x17")))
            return .init(status: 200, body: #"{"chapters":[{"page":1,"title":"Start","level":1}]}"#)
        case "/reader/book/1/3/translated":
            #expect(query.contains(.init(name: "lang", value: "de")))
            #expect(query.contains(.init(name: "w", value: "1000")))
            #expect(query.contains(.init(name: "layout", value: "320x600x17")))
            return .init(status: 202, body: #"{"preparing":0.4}"#)
        case "/reader/book/1/4/translated":
            return .init(status: 200, body: #"{"count":24,"image":"","text":"Hallo","source":"en","translated":true}"#)
        case "/reader/book/1/5/translated":
            return .init(status: 503, body: #"{"error":"unavailable"}"#)
        case "/saved":
            #expect(request.httpMethod == "POST")
            if let body = try stubBody(request) {
                #expect(body["action"] == .string("unfinish"))
                #expect(body["key"] == .string("story|a. writer"))
            }
            return .init(status: 200, body: #"{"wishlist":[],"authors":[],"hidden":[],"yearGoal":5,"finished":[]}"#)
        default:
            Issue.record("Unexpected route \(url.path)")
            return .init(status: 404)
        }
    }
    defer { StubProtocol.unregister(host) }
    let client = try stubClient(host: host, store: store)
    var preferences = ProfilePreferences()
    preferences.set(GoalPreferences(minutes: 45), for: "goal", at: 42)
    let reply = try await client.preferences(since: 3, changes: preferences.batch(), account: "test")
    #expect(reply.rev == 4)
    let author = try await client.author(name: "A. Writer", language: "de")
    #expect(author.books.first?.number == 2.5)
    #expect(author.books.first?.released == "2025-01-03")
    let layout = "320x600x17"
    let search = try await client.searchBook(itemID: "book", file: 1, query: "A+B", layout: layout)
    #expect(search.hits.first?.page == 3)
    #expect(search.more)
    let contents = try await client.readerContents(itemID: "book", file: 1, layout: layout)
    #expect(contents.first?.title == "Start")
    let options = ReaderOptions(width: 1000, layout: layout)
    let waiting = try await client.translatedPage(itemID: "book", file: 1, page: 3, language: "de", options: options)
    guard case .preparing(let progress) = waiting else { Issue.record("Expected preparation"); return }
    #expect(progress == 0.4)
    let result = try await client.translatedPage(itemID: "book", file: 1, page: 4, language: "de", options: options)
    guard case .ready(let page, let source, let translated) = result else { Issue.record("Expected page"); return }
    #expect(page.text == "Hallo")
    #expect(source == "en" && translated)
    await #expect(throws: ClientError.http(status: 503, message: "unavailable")) {
        try await client.translatedPage(itemID: "book", file: 1, page: 5, language: "de", options: options)
    }
    #expect(try await client.saved(.unfinish("story|a. writer"), account: "test").finished.isEmpty)
}

@Test func longLivedSessionReloadsAndRenewsOnValidation() async throws {
    let host = "renewal.example"
    let origin = "https://" + host
    let store = MemorySessionStore()
    StubProtocol.register(host) { request in
        let cookie = "sid=fixture; Secure; HttpOnly; Max-Age=34560000"
        return .init(status: 200, headers: ["Set-Cookie": cookie], body: #"{"username":"test"}"#)
    }
    defer { StubProtocol.unregister(host) }
    let client = try stubClient(host: host, store: store)
    try await client.login(username: "test", password: "example")
    let signedIn = try #require(store.load(origin: origin + "\ntest"))
    #expect(signedIn.expiresAt.timeIntervalSinceNow > 399 * 86_400)
    store.save(.init(sid: signedIn.sid, username: "test", expiresAt: Date().addingTimeInterval(3600)), origin: origin + "\ntest")
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [StubProtocol.self]
    let restored = try AIOBooksClient(server: ServerAddress(host), store: store, configuration: config, profile: "test")
    _ = try await restored.validateSession()
    #expect(try #require(store.load(origin: origin + "\ntest")).expiresAt.timeIntervalSinceNow > 399 * 86_400)
}

@Test func selectedSourceIsReviewedBeforeStartingAStream() async throws {
    let host = "stream-selection.example"
    let requests = Mutex<[(String, Data)]>([])
    StubProtocol.register(host) { request in
        let path = request.url?.path ?? ""
        if path.hasSuffix("/Users/AuthenticateByName") {
            return .init(status: 200, headers: ["Set-Cookie": "sid=fixture; Secure; HttpOnly; Max-Age=3600"], body: #"{"username":"test"}"#)
        }
        let payload = try JSONEncoder().encode(stubBody(request))
        requests.withLock { $0.append((path, payload)) }
        if path == "/download/review" {
            return .init(status: 200, headers: [:], body: #"{"reviewId":"review-1","fields":[],"saveAs":"Book"}"#)
        }
        return .init(status: 200, headers: [:], body: #"{"ok":true,"jobId":"job-1"}"#)
    }
    defer { StubProtocol.unregister(host) }
    let client = try stubClient(host: host)
    try await client.login(username: "test", password: "example")
    let selection = ReleaseSelection(id: "release-1", catalogID: "book-1", language: "en")
    let review = try await client.reviewDownload(selection)
    _ = try await client.startDownload(selection, reviewID: review.reviewId, stream: true)
    let captured = requests.withLock { $0 }
    #expect(captured.map(\.0) == ["/download/review", "/download"])
    let body = try #require(JSONSerialization.jsonObject(with: captured[1].1) as? [String: Any])
    #expect(body["id"] as? String == "release-1")
    #expect(body["reviewId"] as? String == "review-1")
    #expect(body["stream"] as? Bool == true)
}

@Test func conflictSaysThatTheTitleExists() async throws {
    let host = "conflict.example"
    StubProtocol.register(host) { request in
        if request.url?.path.hasSuffix("/Users/AuthenticateByName") == true {
            return .init(status: 200, headers: ["Set-Cookie": "sid=fixture; Secure; HttpOnly; Max-Age=3600"], body: #"{"username":"test"}"#)
        }
        // Any wording: the flag decides.
        return request.url?.path.hasSuffix("review") == true
            ? .init(status: 409, headers: [:], body: #"{"error":"Already there","exists":true}"#)
            : .init(status: 409, headers: [:], body: #"{"error":"Busy"}"#)
    }
    defer { StubProtocol.unregister(host) }
    let client = try stubClient(host: host)
    try await client.login(username: "test", password: "example")
    let selection = ReleaseSelection(id: "r")
    await #expect(throws: ClientError.exists("Already there")) { try await client.reviewDownload(selection) }
    await #expect(throws: ClientError.http(status: 409, message: "Busy")) {
        try await client.startDownload(selection, reviewID: "x", allowFallback: false)
    }
}

@Test func accountRenameKeepsCookieAndStableProgressNamespace() async throws {
    let host = "rename.books.example"
    let store = MemorySessionStore()
    let renamed = Mutex(false)
    StubProtocol.register(host) { request in
        let path = request.url?.path
        let cookie = request.value(forHTTPHeaderField: "Cookie")
        if path == "/register" {
            #expect(cookie == nil)
            return .init(status: 202, body: #"{"ok":true,"status":"pending"}"#)
        }
        if path == "/Users/AuthenticateByName" {
            #expect(cookie == nil)
            return .init(status: 200, headers: ["Set-Cookie": "sid=reader-cookie; Max-Age=600; HttpOnly"],
                         body: #"{"username":"Reader","profileKey":"original"}"#)
        }
        #expect(cookie == "sid=reader-cookie")
        switch path {
        case "/server":
            let decoded = try stubBody(request)
            let body = try #require(decoded)
            if body["action"] == .string("rename") {
                #expect(body["username"] == .string("New Name"))
                #expect(body["current"] == .string("password"))
                renamed.withLock { $0 = true }
            } else {
                #expect(body["action"] == .string("password"))
                #expect(body["password"] == .string("new password"))
            }
            return .init(status: 200, body: #"{"me":"New Name","host":false,"users":[]}"#)
        case "/session":
            let name = renamed.withLock { $0 } ? "New Name" : "Reader"
            return .init(status: 200, body: #"{"username":"\#(name)","profileKey":"original","profiles":[]}"#)
        case "/progress":
            return .init(status: 200, body: #"{"items":{},"now":0}"#)
        case "/logout":
            return .init(status: 200, body: #"{"ok":true}"#)
        default:
            return .init(status: 404)
        }
    }
    defer { StubProtocol.unregister(host) }
    let client = try stubClient(host: host, store: store)
    #expect(try await client.register(username: "Reader", password: "password").status == "pending")
    #expect(try await client.login(username: "Reader", password: "password").profileKey == "original")
    #expect(try await client.renameAccount(username: "New Name", current: "password").me == "New Name")
    #expect(try await client.changePassword("new password", current: "password").me == "New Name")
    #expect(try await client.pullProgress(itemID: nil, account: "original").items.isEmpty)
    await #expect(throws: ClientError.sessionChanged) { try await client.pullProgress(itemID: nil, account: "New Name") }
    let key = "https://" + host + "\noriginal"
    #expect(store.load(origin: key)?.sid == "reader-cookie")
    #expect(store.load(origin: key)?.username == "New Name")
    let reopened = try AIOBooksClient(server: ServerAddress(host), store: store, profile: "original")
    #expect(await reopened.storedUsername == "New Name")
    #expect(await reopened.storedProfileKey == "original")
    #expect(try await client.validateSession().username == "New Name")
    try await client.logout()
    #expect(store.load(origin: key) == nil)
}

@Test func catalogPlaySendsSelectionAndDecodesOutcomes() async throws {
    let host = "play.example"
    StubProtocol.register(host) { request in
        #expect(request.url?.path == "/play")
        let body = try stubBody(request)
        #expect(body == ["catalogId": .string("book-1"), "kind": .string("comic"), "lang": .string("en")])
        return .init(status: 200, body: #"{"ok":true,"pick":true,"message":"Choose a volume"}"#)
    }
    defer { StubProtocol.unregister(host) }
    let client = try stubClient(host: host)
    let result = try await client.play(catalogID: "book-1", kind: .manga, language: "en")
    #expect(result.pick == true)
    #expect(result.message == "Choose a volume")
}
