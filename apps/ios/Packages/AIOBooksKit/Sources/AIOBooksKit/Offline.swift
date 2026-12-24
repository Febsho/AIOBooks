import Foundation

public extension URLError {
    var isConnectivityFailure: Bool {
        [.notConnectedToInternet, .timedOut, .networkConnectionLost, .cannotFindHost,
         .cannotConnectToHost, .dnsLookupFailed, .dataNotAllowed, .internationalRoamingOff,
         .callIsActive].contains(code)
    }
}

public struct ChapterCoverPage: Codable, Equatable, Sendable {
    public let file: Int
    public let page: Int

    public init(file: Int, page: Int) {
        self.file = file
        self.page = page
    }
}

/// Each instance belongs to a single account directory. Server names never become paths.
public struct OfflineLibrary: Sendable {
    private let root: URL
    public private(set) var titles: [String: OfflineTitle] = [:]
    public private(set) var items: [LibraryItem]
    public private(set) var series: [MangaSeries]
    public private(set) var pendingChapterCovers: [String: ChapterCoverPage]
    private var seriesGaps: [String: [String]]

    public init(account: URL) throws {
        var directory = account.appending(path: "offline")
        let manager = FileManager.default
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
        root = directory
        items = (try? directory.appending(path: "library.json").read([LibraryItem].self)) ?? []
        series = (try? directory.appending(path: "series.json").read([MangaSeries].self)) ?? []
        pendingChapterCovers = (try? directory.appending(path: "chapter-covers.json").read([String: ChapterCoverPage].self)) ?? [:]
        seriesGaps = (try? directory.appending(path: "series-gaps.json").read([String: [String]].self)) ?? [:]
        for url in try manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
            guard UUID(uuidString: url.lastPathComponent) != nil,
                  let record = try? url.appending(path: "manifest.json").read(OfflineTitle.Record.self)
            else { continue }
            titles[record.item.id] = OfflineTitle(directory: url, record: record)
            if !items.contains(where: { $0.id == record.item.id }) { items.append(record.item) }
        }
    }

    public mutating func queueChapterCover(_ page: ChapterCoverPage?, for id: String) throws {
        var next = pendingChapterCovers
        next[id] = page
        try root.appending(path: "chapter-covers.json").write(next)
        pendingChapterCovers = next
    }

    public func gaps(for id: String) -> [String] { seriesGaps[id] ?? [] }

    public mutating func cacheGaps(_ gaps: [String], for id: String) throws {
        guard seriesGaps[id] != gaps else { return }
        var next = seriesGaps
        next[id] = gaps
        try root.appending(path: "series-gaps.json").write(next)
        seriesGaps = next
    }

    public mutating func update(_ library: [LibraryItem], series: [MangaSeries]? = nil) throws {
        let itemsByID = Dictionary(library.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for (id, title) in titles where itemsByID[id]?.files != title.item.files || itemsByID[id]?.kind != title.item.kind {
            try remove(id)
        }
        try root.appending(path: "library.json").write(library)
        items = library
        let pending = pendingChapterCovers.filter { itemsByID[$0.key] != nil }
        if pending != pendingChapterCovers {
            try root.appending(path: "chapter-covers.json").write(pending)
            pendingChapterCovers = pending
        }
        if let series, self.series != series {
            try root.appending(path: "series.json").write(series)
            self.series = series
        }
    }

    public mutating func prepare(_ item: LibraryItem, options: ReaderOptions) throws -> OfflineTitle {
        if let existing = titles[item.id] { return existing }
        guard !item.files.isEmpty else { throw ClientError.invalidResponse }
        let directory = root.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let title = OfflineTitle(directory: directory, record: .init(item: item, options: options))
        try title.persist()
        titles[item.id] = title
        return title
    }

    public mutating func publish(_ title: OfflineTitle) throws {
        guard title.complete, titles[title.item.id]?.directory == title.directory else {
            throw CancellationError()
        }
        try title.persist()
        titles[title.item.id] = title
    }

    public mutating func remove(_ id: String) throws {
        guard let title = titles[id] else { return }
        try FileManager.default.removeItem(at: title.directory)
        titles[id] = nil
    }
}

public struct OfflineTitle: Sendable {
    fileprivate struct Record: Codable, Sendable {
        let item: LibraryItem
        let options: ReaderOptions
        var complete = false
    }
    fileprivate let directory: URL
    fileprivate var record: Record
    public var identity: String { directory.lastPathComponent }
    public var item: LibraryItem { record.item }
    public var options: ReaderOptions { record.options }
    public var complete: Bool { record.complete }
    public var created: Date {
        (try? directory.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
    }

    @concurrent public func storageBytes() async -> Int64 {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileAllocatedSizeKey, .fileSizeKey]
        guard let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys)) else { return 0 }
        return files.reduce(0) { total, url in
            guard let values = try? url.resourceValues(forKeys: keys), values.isRegularFile == true else { return total }
            return total + Int64(values.fileAllocatedSize ?? values.fileSize ?? 0)
        }
    }
    fileprivate func persist() throws { try directory.appending(path: "manifest.json").write(record) }

    private var timelineURL: URL { directory.appending(path: "timeline.json") }
    private func contentsURL(_ file: Int) -> URL { directory.appending(path: "contents-\(file).json") }
    public func chapters(file: Int) -> [ReaderChapter]? {
        guard complete, item.files.indices.contains(file) else { return nil }
        return try? contentsURL(file).read([ReaderChapter].self)
    }
    @concurrent public func cacheContents(client: AIOBooksClient, allowsCellular: Bool) async {
        guard complete, hasRenderedPages else { return }
        for file in item.files.indices where !exportOnly(file) {
            guard !Task.isCancelled else { return }
            let destination = contentsURL(file)
            if FileManager.default.fileExists(atPath: destination.path) { continue }
            do {
                let chapters = try await client.readerContents(itemID: item.id, file: file, layout: options.layout,
                                                               allowsCellular: allowsCellular)
                try Task.checkCancellation()
                try destination.write(chapters)
            } catch ClientError.http(404, _) { return }
            catch { }
        }
    }

    private func suffix(_ file: Int) -> String {
        let part = item.files[file]
        let suffix = part.ext.isEmpty ? (part.name as NSString).pathExtension : part.ext
        return suffix.lowercased().filter { $0.isLetter || $0.isNumber }
    }
    private func resourceURL(_ file: Int) -> URL {
        directory.appending(path: "file-\(file)." + suffix(file))
    }
    // The server exposes these formats only through /media, without rendered pages.
    private func exportOnly(_ file: Int) -> Bool {
        ["azw", "azw3", "cbr"].contains(suffix(file))
    }
    public func original(_ file: Int) -> URL? {
        guard complete, item.files.indices.contains(file), exportOnly(file) else { return nil }
        return resourceURL(file)
    }
    private func pageURL(_ file: Int, _ page: Int) -> URL {
        directory.appending(path: "\(file)-\(page).json")
    }
    public func audio(_ file: Int) -> URL? {
        guard complete, item.kind == .audio, item.files.indices.contains(file) else { return nil }
        return resourceURL(file)
    }
    public func timeline() throws -> TimelineResponse {
        guard complete else { throw ClientError.invalidResponse }
        return try timelineURL.read(TimelineResponse.self)
    }
    @concurrent public func page(file: Int, page: Int) async throws -> ReaderPage {
        guard complete else { throw ClientError.invalidResponse }
        return try pageURL(file, page).read(ReaderPage.self)
    }

    private var wholeFiles: [Int] {
        item.files.indices.filter { item.kind == .audio || exportOnly($0) }
    }
    public var hasRenderedPages: Bool { wholeFiles.count < item.files.count }

    // Only atomic writes and finished URLSession files are checkpoints. A relaunch
    // retries the interrupted unit with the original layout, even after rotation.
    @concurrent public func transfer(client: AIOBooksClient, downloader: (any OfflineFileDownloader)? = nil,
                                     allowsCellular: Bool = true,
                                     progress: @escaping @Sendable (Double) async -> Void) async throws -> Self {
        try Task.checkCancellation()
        let manager = FileManager.default
        if item.kind == .audio && !manager.fileExists(atPath: timelineURL.path) {
            let timeline = try await client.timeline(itemID: item.id, allowsCellular: allowsCellular)
            guard timeline.tracks.count == item.files.count else { throw ClientError.invalidResponse }
            try timelineURL.write(timeline)
        }
        let total = Double(item.files.count)
        let files = wholeFiles
        if let downloader, !files.isEmpty {
            let paths = Dictionary(uniqueKeysWithValues: files.map {
                (resourceURL($0), endpoint(["media", item.id, String($0)]))
            })
            try await client.downloadFiles(paths, using: downloader, allowsCellular: allowsCellular) { fraction in
                Task { await progress(fraction * Double(files.count) / total) }
            }
            try Task.checkCancellation()
            guard paths.keys.allSatisfy({ manager.fileExists(atPath: $0.path) }) else {
                throw ClientError.invalidResponse
            }
        } else {
            for (index, file) in files.enumerated() {
                try Task.checkCancellation()
                let url = resourceURL(file)
                if !manager.fileExists(atPath: url.path) {
                    let temporary = directory.appending(path: "part")
                    defer { try? manager.removeItem(at: temporary) }
                    if manager.fileExists(atPath: temporary.path) { try manager.removeItem(at: temporary) }
                    let response = try await client.downloadResource(endpoint(["media", item.id, String(file)]), to: temporary, allowsCellular: allowsCellular) { fraction in
                        Task { await progress((Double(index) + fraction) / total) }
                    }
                    guard response.statusCode == 200,
                          (try temporary.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) > 0
                    else { throw ClientError.invalidResponse }
                    try manager.moveItem(at: temporary, to: url)
                }
                await progress(Double(index + 1) / total)
            }
        }
        var finished = files.count
        for file in item.files.indices where item.kind != .audio && !exportOnly(file) {
            var count = 1
            var index = 0
            while index < count {
                try Task.checkCancellation()
                let url = pageURL(file, index)
                if index == 0 || !manager.fileExists(atPath: url.path) {
                    let cached = try? url.read(ReaderPage.self)
                    let page: ReaderPage
                    if let cached { page = cached }
                    else {
                        page = try await client.readerPage(itemID: item.id, file: file, page: index, options: options, allowsCellular: allowsCellular)
                    }
                    guard (1...100_000).contains(page.count), index == 0 || page.count == count,
                          page.image.isEmpty || page.inlineImage != nil else { throw ClientError.invalidResponse }
                    count = page.count
                    if cached == nil { try url.write(page) }
                }
                index += 1
                await progress((Double(finished) + Double(index) / Double(count)) / total)
            }
            finished += 1
        }
        try Task.checkCancellation()
        var result = self
        result.record.complete = true
        return result
    }
}

private extension URL {
    func read<T: Decodable>(_ type: T.Type) throws -> T {
        try JSONDecoder().decode(type, from: Data(contentsOf: self))
    }
    func write(_ value: some Encodable) throws {
        try JSONEncoder().encode(value).write(to: self, options: .atomic)
    }
}
