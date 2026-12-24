import Foundation

/// A place in a title with an optional note. Synced between the devices of one profile.
public struct Bookmark: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public var item = ""
    public var file = 0
    /// Page index and page count of the layout in which it was made.
    public var page = 0
    public var count = 0
    /// Position inside the file, 0 to 1. Other layouts have other page numbers.
    public var place = 0.0
    public var label = ""
    public var text = ""
    /// Set for a saved quote, with the title it is from.
    public var quote = ""
    public var title = ""
    public var author = ""
    public var created: Int64 = 0
    public var at: Int64 = 0
    public var deleted = false
    /// Not on the server yet. Never sent.
    public var unsent = false

    private enum CodingKeys: String, CodingKey {
        case id, item, file, page, count, place, label, text, quote, title, author, created, at, deleted, unsent
    }

    public init(id: String = UUID().uuidString.lowercased(), item: String, file: Int, page: Int, count: Int,
                label: String, text: String) {
        self.id = id
        self.item = item
        self.file = file
        self.page = page
        self.count = count
        self.place = count > 0 ? min(1, max(0, Double(page) / Double(count))) : 0
        self.label = label
        self.text = text
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        at = try values.decode(Int64.self, forKey: .at)
        item = try values.decodeIfPresent(String.self, forKey: .item) ?? ""
        file = try values.decodeIfPresent(Int.self, forKey: .file) ?? 0
        page = try values.decodeIfPresent(Int.self, forKey: .page) ?? 0
        count = try values.decodeIfPresent(Int.self, forKey: .count) ?? 0
        place = try values.decodeIfPresent(Double.self, forKey: .place) ?? 0
        label = try values.decodeIfPresent(String.self, forKey: .label) ?? ""
        text = try values.decodeIfPresent(String.self, forKey: .text) ?? ""
        quote = try values.decodeIfPresent(String.self, forKey: .quote) ?? ""
        title = try values.decodeIfPresent(String.self, forKey: .title) ?? ""
        author = try values.decodeIfPresent(String.self, forKey: .author) ?? ""
        created = try values.decodeIfPresent(Int64.self, forKey: .created) ?? 0
        deleted = try values.decodeIfPresent(Bool.self, forKey: .deleted) ?? false
        unsent = try values.decodeIfPresent(Bool.self, forKey: .unsent) ?? false
    }

    /// The page this place has in a layout with `total` pages.
    public func page(of total: Int) -> Int {
        guard total > 0 else { return 0 }
        return min(total - 1, max(0, count == total ? page : Int(place * Double(total) + 1e-6)))
    }

    var body: JSONObject {
        if deleted { return ["id": .string(id), "at": .integer(at), "deleted": .bool(true)] }
        var result: JSONObject = ["id": .string(id), "item": .string(item), "file": .integer(Int64(file)),
                "page": .integer(Int64(page)), "count": .integer(Int64(count)), "place": .number(place),
                "label": .string(String(label.prefix(200))), "text": .string(text),
                "created": .integer(created), "at": .integer(at)]
        if !quote.isEmpty {
            result["quote"] = .string(String(quote.prefix(2000)))
            result["title"] = .string(String(title.prefix(300)))
            result["author"] = .string(String(author.prefix(200)))
        }
        return result
    }
}

/// All bookmarks of a profile, usable offline. The newest change of a bookmark wins.
public struct BookmarkShelf: Codable, Equatable, Sendable {
    public static let noteLimit = 4000
    private var rows: [String: Bookmark] = [:]
    public init() {}

    public func bookmarks(of item: String) -> [Bookmark] {
        rows.values.filter { !$0.deleted && $0.item == item }
            .sorted { ($0.file, $0.place, $0.created, $0.id) < ($1.file, $1.place, $1.created, $1.id) }
    }

    public var quotes: [Bookmark] {
        rows.values.filter { !$0.deleted && !$0.quote.isEmpty }.sorted { ($0.created, $0.id) > ($1.created, $1.id) }
    }

    /// Small enough for one request, whatever the notes hold.
    public var unsent: [Bookmark] {
        Array(rows.values.filter(\.unsent).sorted { ($0.at, $0.id) < ($1.at, $1.id) }.prefix(3))
    }

    private mutating func put(_ bookmark: Bookmark, _ now: Int64) {
        var next = bookmark
        next.at = max(now, (rows[bookmark.id]?.at ?? 0) + 1)
        next.unsent = true
        rows[next.id] = next
    }

    public mutating func add(_ bookmark: Bookmark, now: Int64 = .now) {
        var next = bookmark
        next.created = now
        next.text = String(bookmark.text.prefix(Self.noteLimit))
        put(next, now)
    }

    public mutating func edit(_ id: String, text: String, now: Int64 = .now) {
        guard var row = rows[id], !row.deleted else { return }
        row.text = String(text.prefix(Self.noteLimit))
        put(row, now)
    }

    public mutating func remove(_ id: String, now: Int64 = .now) {
        guard var row = rows[id] else { return }
        row.deleted = true
        put(row, now)
    }

    /// Takes over the server's list, except for what changed here while the request was running.
    public mutating func merge(_ remote: [Bookmark], sent: [Bookmark]) {
        let answered = Dictionary(sent.map { ($0.id, $0.at) }, uniquingKeysWith: { first, _ in first })
        var next = Dictionary(remote.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for (id, row) in rows where row.unsent && answered[id] != row.at { next[id] = row }
        rows = next
    }
}

extension Int64 {
    public static var now: Int64 { Int64(Date().timeIntervalSince1970 * 1000) }
}

public struct ActivityReply: Decodable, Sendable {
    /// What the other devices of this profile recorded.
    public let others: ActivityHistory
    /// History up to this moment was cleared for all devices.
    public let cleared: Int64
    /// Titles taken out of the statistics, with the moment.
    public let removed: [String: Int64]?
    /// Titles of the history, also those that left the library.
    public let titles: [String: StatTitle]?
}

public struct StatTitle: Codable, Equatable, Sendable {
    public let title: String
    public let author: String
}

extension AIOBooksClient {
    public func syncBookmarks(_ changes: [Bookmark], account: String) async throws -> [Bookmark] {
        struct Reply: Decodable { let bookmarks: [Bookmark] }
        let reply: Reply = try await post("/bookmarks", ["changes": .array(changes.map { .object($0.body) })],
                                          account: account)
        return reply.bookmarks
    }

    public func syncActivity(_ days: ActivityHistory = .init(), device: String, clear: Bool = false,
                             account: String) async throws -> ActivityReply {
        var body: JSONObject = ["device": .string(device)]
        body["days"] = try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(days))
        if clear { body["action"] = .string("clear") }
        return try await post("/stats", body, account: account)
    }

    public func removeActivity(item: String, device: String, account: String) async throws -> ActivityReply {
        try await post("/stats", ["action": .string("remove"), "item": .string(item), "device": .string(device),
                                  "days": .object([:])], account: account)
    }
}
