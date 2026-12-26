import Foundation

public struct MangaChapter: Codable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let author: String
    public let number: String?
    public let volume: String?
    public let label: String?
    /// A folder the reader made, not a series of a catalog.
    public var custom: Bool?
    /// A series of books, comics or audiobooks grouped from metadata.
    public var auto: Bool?
}

public struct MangaSeries: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let title: String
    public let author: String
    public let cover: String
    public let chapters: [String]
    public var custom: Bool? = nil
    public var auto: Bool? = nil
    public var kind: String? = nil

    public var isOwnFolder: Bool { custom == true }
    public var isTitleFolder: Bool { custom == true || auto == true }

    public static func folders(in items: [LibraryItem], summaries: [Self] = []) -> [Self] {
        let series = Dictionary(summaries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let membership = Dictionary(summaries.flatMap { folder in folder.chapters.map { ($0, folder.id) } },
                                    uniquingKeysWith: { first, _ in first })
        let grouped = Dictionary(grouping: items) { membership[$0.id] ?? $0.chapter?.id }
        return grouped.compactMap { id, chapters in
            guard let id else { return nil }
            let summary = series[id]
            let chapter = chapters.first?.chapter
            let serverOrder = Dictionary((summary?.chapters ?? []).enumerated().map { ($0.element, $0.offset) },
                                         uniquingKeysWith: { first, _ in first })
            let hasServerOrder = chapters.allSatisfy { serverOrder[$0.id] != nil }
            let ordered = chapters.sorted { a, b in
                if hasServerOrder { return (serverOrder[a.id] ?? 0) < (serverOrder[b.id] ?? 0) }
                return (number(a.chapter?.number), number(a.chapter?.volume), a.title, a.id) <
                    (number(b.chapter?.number), number(b.chapter?.volume), b.title, b.id)
            }
            return Self(id: id, title: summary?.title ?? chapter?.title ?? "",
                        author: summary?.author ?? chapter?.author ?? "",
                        cover: summary?.cover ?? endpoint(["library", "series", id, "cover"]),
                        chapters: ordered.map(\.id), custom: summary?.custom ?? chapter?.custom,
                        auto: summary?.auto ?? chapter?.auto,
                        kind: summary?.kind ?? chapters.first?.kind.rawValue ?? "manga")
        }.sorted { ($0.title, $0.id) < ($1.title, $1.id) }
    }

    private static func number(_ value: String?) -> Double {
        value.flatMap(Double.init).flatMap { $0.isFinite ? $0 : nil } ?? .infinity
    }

    public static func isRead(_ position: Position?) -> Bool {
        guard let position else { return false }
        return position.reset != true && position.done >= 1
    }

    public func continuation(positions: [String: Position], available: Set<String>) -> String? {
        var next: String?
        var latest: Int64 = -1
        for id in chapters where available.contains(id) && !Self.isRead(positions[id]) {
            let at = positions[id].flatMap { $0.reset == true ? nil : $0.at } ?? 0
            if at > latest {
                next = id
                latest = at
            }
        }
        return next
    }

    public static func gaps(in chapters: [LibraryItem], known: [String] = []) -> [String] {
        let owned = Set(chapters.compactMap { $0.chapter?.number }.map(number))
        let last = owned.filter { $0 >= 1 && $0 <= 5000 && $0.rounded() == $0 }.max().map(Int.init) ?? 0
        let observed = (0..<last).map { String($0 + 1) }
        return Set(known + observed).filter {
            let value = number($0)
            return value.isFinite && !owned.contains(value)
        }.sorted { (number($0), $0) < (number($1), $1) }
    }
}

public struct SeriesGaps: Decodable, Sendable {
    public let gaps: [String]
}

public struct SeriesChapterSearch: Decodable, Sendable {
    public let book: Book
    public let number: String
}

public struct DeletedChapters: Decodable, Sendable {
    public let deleted: [String]
    public let failed: [String: String]
}

public struct SeriesTrackerMatch: Decodable, Sendable {
    public let match: TrackerMatch?
    public let connected: Bool
}

public extension AIOBooksClient {
    func seriesGaps(id: String) async throws -> SeriesGaps {
        try await post(endpoint(["library", "series", id]), ["action": .string("gaps")])
    }

    func findSeriesChapter(id: String, number: String) async throws -> SeriesChapterSearch {
        try await post(endpoint(["library", "series", id]), ["action": .string("find-chapter"), "number": .string(number)])
    }

    func deleteReadChapters(id: String) async throws -> DeletedChapters {
        try await post(endpoint(["library", "series", id]), ["action": .string("delete-read")])
    }

    func chapterCover(id: String, file: Int = 0, page: Int? = nil) async throws -> Success {
        var body: JSONObject = ["action": .string(page == nil ? "reset" : "save")]
        if let page {
            body["file"] = .integer(Int64(file))
            body["page"] = .integer(Int64(page))
        }
        return try await post(endpoint(["library", id, "chapter-cover"]), body)
    }

    func seriesTrackerMatch(id: String) async throws -> SeriesTrackerMatch {
        try await post("/tracking", ["action": .string("match"), "service": .string("anilist"), "item": .string(id)])
    }

    func searchSeriesTracker(id: String, query: String) async throws -> TrackerMatches {
        try await post("/tracking", ["action": .string("search"), "service": .string("anilist"),
                                     "item": .string(id), "query": .string(query)])
    }
}

public struct CoverCandidates: Decodable, Sendable {
    public struct Candidate: Decodable, Sendable, Identifiable {
        public let id: String
        public let provider: String
        public let cover: String
    }

    public let status: String?
    public let candidates: [Candidate]
}

public extension AIOBooksClient {
    func seriesCoverCandidates(id: String) async throws -> CoverCandidates {
        let path = endpoint(["library", "series", id, "covers"])
        for _ in 0..<4 {
            let result: CoverCandidates = try await post(path, ["action": .string("search")])
            if result.status != "searching" { return result }
            try await Task.sleep(for: .seconds(2))
        }
        return try await post(path, ["action": .string("search")])
    }

    func chooseSeriesCover(id: String, candidate: String? = nil) async throws -> Success {
        var body: JSONObject = ["action": .string(candidate == nil ? "reset" : "choose")]
        body["candidate"] = candidate.map(JSONValue.string)
        return try await post(endpoint(["library", "series", id, "covers"]), body)
    }

    func chooseSeriesCover(id: String, item: String) async throws -> Success {
        try await post(endpoint(["library", "series", id, "covers"]),
                       ["action": .string("member"), "item": .string(item)])
    }

    func uploadSeriesCover(id: String, image: String) async throws -> Success {
        try await post(endpoint(["library", "series", id, "covers"]),
                       ["action": .string("upload"), "image": .string(image)])
    }

    func orderFolder(id: String, items: [String]) async throws -> OwnFolders {
        try await post("/folders", ["action": .string("order"), "series": .string(id),
                                    "items": .array(items.map { .string($0) })])
    }
}
