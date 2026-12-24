import Foundation

public struct PreferenceEntry: Codable, Equatable, Sendable {
    public let value: JSONValue
    public let at: Int64
}

public struct PreferenceDelta: Codable, Sendable {
    public let rev: Int
    public let values: [String: PreferenceEntry]

    public init(rev: Int, values: [String: PreferenceEntry]) {
        self.rev = rev
        self.values = values
    }
}

public struct ProfilePreferences: Codable, Equatable, Sendable {
    public private(set) var revision = 0
    public private(set) var entries: [String: PreferenceEntry] = [:]
    public private(set) var pending: [String: PreferenceEntry] = [:]

    public init() {}

    public func get<Value: Decodable>(_ key: String, as type: Value.Type = Value.self) -> Value? {
        guard let value = entries[key]?.value, value != .null,
              let data = try? JSONEncoder().encode(value) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    @discardableResult
    public mutating func set<Value: Encodable>(_ value: Value?, for key: String, at: Int64) -> Bool {
        guard key.range(of: #"^[a-z][A-Za-z0-9._-]{0,95}$"#, options: .regularExpression) != nil,
              let data = try? JSONEncoder().encode(value), data.count <= 39_000,
              let json = try? JSONDecoder().decode(JSONValue.self, from: data),
              entries[key]?.value != json else { return false }
        let entry = PreferenceEntry(value: json, at: max(at, (entries[key]?.at ?? 0) + 1, 1))
        entries[key] = entry
        pending[key] = entry
        return true
    }

    public func batch() -> [String: PreferenceEntry] {
        var result: [String: PreferenceEntry] = [:]
        var size = 0
        for key in pending.keys.sorted() {
            guard let entry = pending[key], let bytes = try? JSONEncoder().encode([key: entry]) else { continue }
            if size + bytes.count > 62_000 { break }
            result[key] = entry
            size += bytes.count
        }
        return result
    }

    public mutating func merge(_ delta: PreferenceDelta, sent: [String: PreferenceEntry]) {
        revision = delta.rev
        for (key, entry) in sent where pending[key] == entry { pending[key] = nil }
        for (key, entry) in delta.values {
            if let edit = pending[key], edit.at >= entry.at { continue }
            if pending[key] != nil { pending[key] = nil }
            entries[key] = entry
        }
    }

    public var collections: [BookCollection] {
        entries.keys.compactMap { key -> BookCollection? in
            guard key.hasPrefix("collection."), let id = UUID(uuidString: String(key.dropFirst(11))),
                  var value: BookCollection = get(key) else { return nil }
            value.id = id
            return value
        }.sorted { ($0.created, $0.id.uuidString) < ($1.created, $1.id.uuidString) }
    }
}

public struct BookCollection: Codable, Identifiable, Equatable, Sendable {
    public var id = UUID()
    public var name: String
    /// Titles added by hand. An automatic collection also shows what its rule finds.
    public var items: [String]
    public let created: Int64
    public var icon: String?
    public var rule: CollectionRule?
    /// Keys of newer clients, kept when this one saves.
    private var extra: JSONObject = [:]

    enum CodingKeys: String, CodingKey, CaseIterable { case name, items, created, icon, rule }

    public init(name: String, items: [String] = [], created: Int64, icon: String? = nil, rule: CollectionRule? = nil) {
        self.name = name
        self.items = items
        self.created = created
        self.icon = icon
        self.rule = rule
    }

    public init(from decoder: any Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        name = try fields.decode(String.self, forKey: .name)
        items = try fields.decodeIfPresent([String].self, forKey: .items) ?? []
        created = (try? fields.decode(Int64.self, forKey: .created)) ?? 0
        icon = try? fields.decode(String.self, forKey: .icon)
        rule = try? fields.decode(CollectionRule.self, forKey: .rule)
        extra = try decoder.singleValueContainer().decode(JSONObject.self)
        for key in CodingKeys.allCases {
            // A rule or an icon this client cannot read stays as it is until it is replaced.
            if key == .rule, rule == nil, extra[key.rawValue] != .null { continue }
            if key == .icon, icon == nil, extra[key.rawValue] != .null { continue }
            extra[key.rawValue] = nil
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var wire = extra
        wire["name"] = .string(name)
        wire["items"] = .array(items.map(JSONValue.string))
        wire["created"] = .integer(created)
        if let icon { wire["icon"] = .string(icon) }
        if let rule {
            wire["rule"] = try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(rule))
        }
        try wire.encode(to: encoder)
    }

    /// The rule was written by a newer client in a form this one cannot read.
    public var unreadableRule: Bool { rule == nil && extra["rule"] != nil }

    /// Puts another version in the place of a deleted title.
    /// - Returns: Whether the collection changed.
    @discardableResult public mutating func replace(_ deleted: String, with versions: [String]) -> Bool {
        guard let index = items.firstIndex(of: deleted), let next = versions.first else { return false }
        if items.contains(where: versions.contains) { items.remove(at: index) } else { items[index] = next }
        return true
    }

    public var key: String { "collection." + id.uuidString.lowercased() }
}

public struct HomePreferences: Codable, Equatable, Sendable {
    public static let sections = ["continue", "stats", "goal", "recent", "next", "downloads",
                                  "collections", "wishlist", "finished", "library"]
    public var order: [String]
    public var hidden: [String]

    public init(order: [String] = sections, hidden: [String] = []) {
        self.order = order
        self.hidden = hidden
    }

    public var ordered: [String] {
        var seen = Set<String>()
        return (order + Self.sections).filter { Self.sections.contains($0) && seen.insert($0).inserted }
    }
}

/// The parts of the library page; the web client keeps the same key "libraryParts".
public struct LibraryParts: Codable, Equatable, Sendable {
    public static let sections = ["wishlist", "collections", "resume", "titles"]
    public var order: [String]?
    public var hidden: [String]?

    public init(order: [String]? = nil, hidden: [String]? = nil) {
        self.order = order
        self.hidden = hidden
    }

    public var ordered: [String] {
        var seen = Set<String>()
        return ((order ?? []) + Self.sections).filter { Self.sections.contains($0) && seen.insert($0).inserted }
    }

    public func shows(_ section: String) -> Bool { hidden?.contains(section) != true }
}

public struct LibraryPreferences: Codable, Equatable, Sendable {
    public var view: String
    public var sort: String
    public var group: String
    public init(view: String = "grid", sort: String = "recent", group: String = "") {
        self.view = view
        self.sort = sort
        self.group = group
    }
}

public struct ReaderPreferences: Codable, Equatable, Sendable {
    public var layout: String
    public var size: String
    public var tone: String
    public var turn: String
    public var rtl: Bool
    public var edges: Bool
    public var preload: Bool
    public var translateTo: String

    public init(layout: String, size: String, tone: String, turn: String, rtl: Bool, edges: Bool,
                preload: Bool, translateTo: String) {
        self.layout = layout
        self.size = size
        self.tone = tone
        self.turn = turn
        self.rtl = rtl
        self.edges = edges
        self.preload = preload
        self.translateTo = translateTo
    }
}

public struct TitlePreferences: Codable, Equatable, Sendable {
    public var font: Int?
    public var speed: Double?
    public init(font: Int? = nil, speed: Double? = nil) {
        self.font = font
        self.speed = speed
    }
}

public struct GoalPreferences: Codable, Equatable, Sendable {
    public var minutes: Int
    public init(minutes: Int) { self.minutes = minutes }
}

public extension AIOBooksClient {
    func preferences(since: Int, changes: [String: PreferenceEntry], account: String) async throws -> PreferenceDelta {
        let wire = try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(changes))
        return try await post("/preferences", ["since": .integer(Int64(since)), "changes": wire], account: account)
    }
}
