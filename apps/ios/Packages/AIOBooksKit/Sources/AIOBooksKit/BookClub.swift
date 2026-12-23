import Foundation

public struct ClubTitle: Codable, Hashable, Sendable, Identifiable {
    public var id: String { key }
    public let title: String
    public let author: String
    public let kind: BookKind

    public init(_ title: String, _ author: String, _ kind: BookKind) {
        self.title = title
        self.author = author
        self.kind = kind
    }

    public var key: String {
        func normalize(_ value: String) -> String {
            value.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                          locale: Locale(identifier: "en_US_POSIX"))
                .split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
        }
        return [kind.rawValue, normalize(title), normalize(author)].joined(separator: "|")
    }
}

public struct ClubProgress: Codable, Sendable {
    private var values: [String: Double] = [:]
    public init() {}

    public func furthest(_ book: ClubTitle) -> Double { values[book.key] ?? 0 }

    public mutating func advance(_ marks: [(ClubTitle, Double)]) -> Bool {
        var changed = false
        for (book, value) in marks where (0...1).contains(value) {
            let key = book.key
            if value > (values[key] ?? 0) {
                values[key] = value
                changed = true
            }
        }
        return changed
    }
}

public enum ClubError: String, LocalizedError {
    case invalid = "Invalid Book club file or note."
    case mismatch = "These notes belong to a different title, author or format."
    case full = "Note limit reached. Delete some notes first."
    case large = "Book club files must be 256 KB or smaller."
    public var errorDescription: String? { rawValue }
}

public struct ClubNotes: Codable, Sendable {
    public struct Note: Codable, Identifiable, Sendable {
        public let id: UUID
        public let progress: Double
        public let label: String
        public let text: String
    }

    // Only the payload travels. A missing sender is exclusively a local ownership marker.
    public struct Entry: Codable, Identifiable, Sendable {
        public let note: Note
        public let sender: String?
        public var id: UUID { note.id }
        public func visible(at furthest: Double) -> Bool {
            sender == nil || furthest >= note.progress
        }
    }

    private struct Payload: Codable {
        let version: Int
        let book: ClubTitle
        let name: String
        let notes: [Note]
    }

    public static let byteLimit = 256 * 1024
    public private(set) var entries: [Entry] = []
    public init() {}

    private static func valid(_ value: String, limit: Int) -> Bool {
        value.utf8.count <= limit * 4 && value.count <= limit &&
        !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        value.unicodeScalars.allSatisfy { !CharacterSet.controlCharacters.contains($0) }
    }

    public static func validName(_ name: String) -> Bool { valid(name, limit: 40) }

    private static func validate(_ note: Note) throws {
        guard (0...1).contains(note.progress), valid(note.label, limit: 80),
              valid(note.text.replacingOccurrences(of: "\n", with: " "), limit: 500)
        else { throw ClubError.invalid }
    }

    public mutating func add(_ text: String, progress: Double, label: String) throws {
        let note = Note(id: UUID(), progress: progress, label: label, text: text)
        try Self.validate(note)
        guard entries.filter({ $0.sender == nil }).count < 100 else { throw ClubError.full }
        entries.append(Entry(note: note, sender: nil))
    }

    public mutating func delete(_ id: UUID) { entries.removeAll { $0.id == id } }

    public func export(book: ClubTitle, name: String) throws -> Data {
        let notes = entries.compactMap { $0.sender == nil ? $0.note : nil }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        let data = try encoder.encode(Payload(version: 1, book: book, name: name, notes: notes))
        _ = try Self.decode(data)
        return data
    }

    private static func decode(_ data: Data) throws -> Payload {
        guard data.count <= byteLimit else { throw ClubError.large }
        guard let file = try? JSONDecoder().decode(Payload.self, from: data),
              file.version == 1, (1...100).contains(file.notes.count), validName(file.name),
              valid(file.book.title, limit: 300),
              file.book.author.isEmpty || valid(file.book.author, limit: 200),
              [.audio, .comic, .ebook, .manga].contains(file.book.kind),
              !file.book.key.contains("||") else { throw ClubError.invalid }
        try file.notes.forEach(validate)
        return file
    }

    public static func title(in data: Data) throws -> ClubTitle { try decode(data).book }

    public mutating func merge(_ data: Data, for book: ClubTitle) throws {
        let file = try Self.decode(data)
        guard file.book.key == book.key else { throw ClubError.mismatch }
        var seen = Set(entries.map(\.id))
        let incoming = file.notes.filter { seen.insert($0.id).inserted }
        guard entries.filter({ $0.sender != nil }).count + incoming.count <= 500
        else { throw ClubError.full }
        entries += incoming.map { Entry(note: $0, sender: file.name) }
    }
}
