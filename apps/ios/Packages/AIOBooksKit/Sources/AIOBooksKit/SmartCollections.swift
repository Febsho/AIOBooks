import Foundation

/// The rule of an automatic collection. It is evaluated on the device.
public struct CollectionRule: Codable, Equatable, Sendable {
    public struct Condition: Codable, Equatable, Hashable, Sendable {
        public var field: String
        public var value: String
        /// As it was read. Whatever this client does not know is written back unchanged.
        private var raw: JSONValue?

        /// Fields this client can evaluate.
        public static let fields: Set<String> = [
            "text", "title", "author", "series", "genre", "publisher", "kind", "language", "status",
            "addedDays", "idleDays", "versions",
        ]
        public var known: Bool { Self.fields.contains(field) }

        public init(_ field: String, _ value: String) {
            self.field = field
            self.value = value
        }

        public init(from decoder: any Decoder) throws {
            let raw = try JSONValue(from: decoder)
            (field, value) = Self.read(raw)
            self.raw = raw
        }

        private static func read(_ raw: JSONValue?) -> (field: String, value: String) {
            guard case .object(let object) = raw else { return ("", "") }
            let field = if case .string(let text) = object["field"] { text } else { "" }
            return switch object["value"] {
            case .string(let text): (field, text)
            case .integer(let number): (field, String(number))
            case .number(let number): (field, String(number))
            default: (field, "")
            }
        }

        public func encode(to encoder: any Encoder) throws {
            let before = Self.read(raw)
            if let raw, before == (field, value) { return try raw.encode(to: encoder) }
            var object: JSONObject = if case .object(let object) = raw { object } else { [:] }
            if object["field"] == nil || before.field != field { object["field"] = .string(field) }
            if object["value"] == nil || before.value != value { object["value"] = .string(value) }
            try object.encode(to: encoder)
        }

        /// Equal when they ask the same, whatever else a newer client wrote.
        public static func == (lhs: Self, rhs: Self) -> Bool { lhs.field == rhs.field && lhs.value == rhs.value }
        public func hash(into hasher: inout Hasher) { hasher.combine(field); hasher.combine(value) }
    }

    public var match: String
    public var conditions: [Condition]
    public var matchesAll: Bool { match == "all" }
    /// Keys of newer clients, kept when this one saves.
    private var extra: JSONObject = [:]

    private enum CodingKeys: String, CodingKey { case match, conditions }

    public init(match: String = "any", conditions: [Condition]) {
        self.match = match
        self.conditions = conditions
    }

    public init(from decoder: any Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        match = try fields.decodeIfPresent(String.self, forKey: .match) ?? "any"
        conditions = try fields.decodeIfPresent([Condition].self, forKey: .conditions) ?? []
        extra = try JSONObject(from: decoder)
        extra["match"] = nil
        extra["conditions"] = nil
    }

    public func encode(to encoder: any Encoder) throws {
        var fields = encoder.container(keyedBy: AnyKey.self)
        for (key, value) in extra { try fields.encode(value, forKey: AnyKey(stringValue: key)) }
        try fields.encode(match, forKey: AnyKey(stringValue: "match"))
        try fields.encode(conditions, forKey: AnyKey(stringValue: "conditions"))
    }

    private struct AnyKey: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.match == rhs.match && lhs.conditions == rhs.conditions
    }

    public enum Status: String, CaseIterable, Sendable { case new, started, finished }

    /// What a rule can ask about a title besides its own fields.
    public struct Facts: Sendable {
        public var status: Status
        /// When the title was last opened, in milliseconds.
        public var opened: Int64
        public var versions: Int
        public var now: Int64

        public init(status: Status = .new, opened: Int64 = 0, versions: Int = 1, now: Int64) {
            self.status = status
            self.opened = opened
            self.versions = versions
            self.now = now
        }
    }

    public func matches(_ item: LibraryItem, _ facts: Facts) -> Bool {
        guard !conditions.isEmpty else { return false }
        return matchesAll ? conditions.allSatisfy { Self.matches($0, item, facts) }
            : conditions.contains { Self.matches($0, item, facts) }
    }

    private static func plain(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                     locale: Locale(identifier: "en_US_POSIX"))
    }

    /// Lowercase words without accents, separated by single spaces. All apps and the website do the same.
    static func words(_ text: String) -> String {
        var result = "", gap = false
        for scalar in text.decomposedStringWithCompatibilityMapping.lowercased().unicodeScalars {
            switch scalar.properties.generalCategory {
            case .nonspacingMark, .spacingMark, .enclosingMark: continue
            case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
                 .decimalNumber, .letterNumber, .otherNumber:
                if gap, !result.isEmpty { result += " " }
                gap = false
                result.unicodeScalars.append(scalar)
            default: gap = true
            }
        }
        return result
    }

    /// Both texts come from `words`. A match begins at the start of a word. A short term such as "thor"
    /// or "idw" also has to end with the word, a plural "s" aside; a longer one may be only its beginning.
    static func found(_ term: String, in text: String) -> Bool {
        guard !term.isEmpty else { return false }
        let start = " " + term, whole = " " + text + " "
        guard term.unicodeScalars.count <= 4 else { return whole.contains(start) }
        return whole.contains(start + " ") || whole.contains(start + "s ")
    }

    private static func matches(_ condition: Condition, _ item: LibraryItem, _ facts: Facts) -> Bool {
        let words = condition.value.split(separator: ",")
            .map { plain($0.trimmingCharacters(in: .whitespacesAndNewlines)) }.filter { !$0.isEmpty }
        guard let first = words.first else { return false }
        func contains(_ texts: String?...) -> Bool {
            let terms = condition.value.split(separator: ",").map { Self.words(String($0)) }
            return texts.contains { text in
                guard let text, !text.isEmpty else { return false }
                let whole = Self.words(text)
                return terms.contains { found($0, in: whole) }
            }
        }
        let day: Int64 = 86_400_000
        switch condition.field {
        case "text": return contains(item.title, item.facets["series"], item.facets["publisher"], item.facets["genres"], item.author)
        case "title": return contains(item.title)
        case "author": return contains(item.author)
        case "series": return contains(item.facets["series"])
        case "genre": return contains(item.facets["genres"])
        case "publisher": return contains(item.facets["publisher"])
        case "kind": return words.contains(item.kind.rawValue)
        case "language": return item.language.map { words.contains(plain($0)) } ?? false
        case "status": return words.contains(facts.status.rawValue)
        case "addedDays":
            guard let days = Int64(first), days > 0, item.addedAt > 0 else { return false }
            return item.addedAt >= facts.now - min(days, 36_500) * day
        case "idleDays":
            guard let days = Int64(first), days > 0, facts.opened > 0 else { return false }
            return facts.status == .started && facts.opened <= facts.now - min(days, 36_500) * day
        case "versions":
            guard let count = Int(first), count > 0 else { return false }
            return facts.versions >= count
        default: return false
        }
    }
}

/// The ready-made automatic collections. All apps and the website offer the same ones.
public struct CollectionTemplate: Identifiable, Sendable {
    public let name: String
    public let icon: String
    public let rule: CollectionRule
    public var id: String { name }

    private init(_ name: String, _ icon: String, _ conditions: (String, String)...) {
        self.name = name
        self.icon = icon
        rule = CollectionRule(conditions: conditions.map { .init($0.0, $0.1) })
    }

    public static let all: [Self] = [
        .init("Marvel", "bolt", ("text", "marvel, spider-man, x-men, avengers, iron man, deadpool, wolverine, daredevil, fantastic four, hulk, thor, captain america, venom")),
        .init("DC", "shield", ("text", "dc comics, batman, superman, wonder woman, justice league, joker, harley quinn, nightwing, green lantern, the flash, sandman")),
        .init("Star Wars", "star", ("text", "star wars, darth vader, mandalorian, jedi")),
        .init("Image & indie", "palette", ("publisher", "image comics, dark horse, boom, idw, oni press")),
        .init("Shonen", "flame", ("genre", "shounen, shonen"), ("text", "naruto, one piece, bleach, dragon ball, jujutsu, my hero academia, boruto, demon slayer, hunter x hunter, black clover")),
        .init("Dark & seinen", "moon", ("genre", "seinen, psychological, horror"), ("text", "berserk, tokyo ghoul, monster, vagabond, vinland, chainsaw man")),
        .init("Comics & manga", "book", ("kind", "comic,manga")),
        .init("Crime & thriller", "search", ("genre", "thriller, crime, mystery, detective")),
        .init("Fantasy worlds", "wand", ("genre", "fantasy, magic, litrpg")),
        .init("Space & sci-fi", "planet", ("genre", "science fiction, sci-fi, space, dystopia")),
        .init("Horror nights", "ghost", ("genre", "horror, ghost, supernatural")),
        .init("Love stories", "heart", ("genre", "romance, love")),
        .init("True stories", "person", ("genre", "biography, history, memoir, true crime")),
        .init("Fresh in", "sparkles", ("addedDays", "30")),
        .init("Almost forgotten", "hourglass", ("idleDays", "30")),
        .init("Not started", "circle", ("status", "new")),
        .init("Finished", "check", ("status", "finished")),
    ]
}
