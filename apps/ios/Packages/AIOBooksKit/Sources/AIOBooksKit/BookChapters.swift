import Foundation

public enum BookChapters {
    public static let byteLimit = 1_048_576
    public static let limit = 2000

    static func valid(_ cuts: [AudioChapter], duration: Double) -> Bool {
        guard cuts.count <= limit, duration.isFinite, duration > 0 else { return false }
        var previous = -1.0
        for cut in cuts {
            guard cut.start >= 0, cut.start > previous, cut.start < duration,
                  cut.title.utf8.count <= 512 else { return false }
            previous = cut.start
        }
        return true
    }

    // The server inserts a zero marker even for files without chapter metadata.
    public static func mediaTrack(_ track: AudioTrack) -> AudioTrack {
        if track.chapters.count == 1, track.chapters.first?.start == 0 {
            return AudioTrack(duration: track.duration)
        }
        return track
    }

    public static func embedded(_ tracks: [AudioTrack]) -> [AudioChapter]? {
        var offset = 0.0
        var result = [AudioChapter]()
        var count = 0
        for track in tracks {
            guard valid(track.chapters, duration: track.duration) else { return nil }
            count += track.chapters.count
            if track.chapters.first?.start != 0 { result.append(.init(start: offset)) }
            result += track.chapters.map { .init(start: offset + $0.start, title: $0.title) }
            guard result.count <= limit else { return nil }
            offset += track.duration
        }
        return count > 1 ? result : nil
    }

    private struct Catalog: Decodable {
        struct Product: Decodable {
            struct Author: Decodable { let name: String }
            let asin, title, subtitle, language: String?
            let authors, narrators: [Author]?
            let runtime_length_min: Double?
        }
        let products: [Product]
    }

    private static func normalized(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                     locale: Locale(identifier: "en_US_POSIX"))
            .components(separatedBy: CharacterSet.alphanumerics.inverted).joined()
    }

    public static func searchable(title: String, author: String) -> Bool {
        [title, author].allSatisfy { $0.utf8.count <= 512 && !normalized($0).isEmpty }
    }

    public static func languageCode(_ value: String?) -> String? {
        guard let value, let code = value.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" }).first else { return nil }
        switch code {
        case "de", "deu", "ger", "german", "deutsch": return "de"
        case "en", "eng", "english": return "en"
        default: return nil
        }
    }

    public static func mainTitle(_ title: String) -> String {
        title.replacingOccurrences(of: #"(?i)\[[^\]]*\]|\([^)]*\)|\b(?:unabridged|ungekürzt)\b"#,
                                   with: "", options: .regularExpression)
            .replacingOccurrences(of: #"(?i)(?:\s+[-–—]\s+|:\s+|,?\s+(?:band|teil|book|vol\.?)\s+\d+\b).*"#,
                                  with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
    }

    private static func tokens(_ text: String) -> Set<String> {
        Set(text.components(separatedBy: CharacterSet.alphanumerics.inverted).map(normalized).filter { !$0.isEmpty })
    }

    public static func tolerance(_ duration: Double) -> Double { max(180, duration * 0.02) }

    public enum Store: String, Sendable, CaseIterable {
        case de, com
        public var region: String { self == .com ? "us" : "de" }
    }

    public struct Edition: Identifiable, Sendable {
        public let asin, title, subtitle, language: String
        public let authors: [String]
        public let narrator: String
        public let duration: Double
        public let store: Store
        public var id: String { store.region + asin }
    }

    public static func editions(_ data: Data, store: Store) throws -> [Edition] {
        guard data.count <= byteLimit else { return [] }
        let products = try JSONDecoder().decode(Catalog.self, from: data).products
        guard products.count <= 10 else { return [] }
        return products.compactMap { product in
            let authors = product.authors ?? [], narrators = product.narrators ?? []
            guard let id = product.asin, id.utf8.count == 10,
                  id.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) }),
                  let minutes = product.runtime_length_min, minutes > 0, minutes <= 1_000_000,
                  let name = product.title, name.utf8.count <= 512, !normalized(name).isEmpty,
                  (product.subtitle ?? "").utf8.count <= 512, (product.language ?? "").utf8.count <= 64,
                  authors.count <= 20, narrators.count <= 20,
                  (authors + narrators).allSatisfy({ $0.name.utf8.count <= 512 && !normalized($0.name).isEmpty })
            else { return nil }
            return Edition(asin: id, title: name, subtitle: product.subtitle ?? "", language: product.language ?? "",
                           authors: authors.map(\.name).filter { !$0.contains(" — ") },
                           narrator: narrators.map(\.name).joined(separator: ", "), duration: minutes * 60, store: store)
        }
    }

    public static func matches(_ editions: [Edition], title: String, author: String, duration: Double,
                               language: String?) -> [Edition] {
        guard searchable(title: title, author: author), duration.isFinite, duration > 0 else { return [] }
        let name = normalized(mainTitle(title)), names = tokens(author)
        return editions.filter { edition in
            if let local = languageCode(language), !edition.language.isEmpty,
               languageCode(edition.language) != local { return false }
            return !name.isEmpty && normalized(mainTitle(edition.title)) == name &&
                abs(edition.duration - duration) <= tolerance(duration) &&
                edition.authors.contains { names.isSuperset(of: tokens($0)) }
        }.sorted { abs($0.duration - duration) < abs($1.duration - duration) }
    }

    public static func candidates(_ data: Data, title: String, author: String, duration: Double,
                                  language: String? = nil) throws -> [String] {
        matches(try editions(data, store: .com), title: title, author: author,
                duration: duration, language: language).map(\.asin)
    }

    private struct Response: Decodable {
        struct Entry: Decodable {
            let title: String
            let startOffsetMs, lengthMs: Double
        }
        let asin, region: String?
        let chapters: [Entry]
        let runtimeLengthMs: Double
        let brandIntroDurationMs: Double?
    }

    public static func parse(_ data: Data, duration: Double, edition: Edition? = nil, manual: Bool = false) throws -> (cuts: [AudioChapter], difference: Double)? {
        guard data.count <= byteLimit, duration.isFinite, duration > 0 else { return nil }
        let response = try JSONDecoder().decode(Response.self, from: data)
        if let edition, response.asin != edition.asin || response.region != edition.store.region { return nil }
        let runtime = response.runtimeLengthMs / 1000
        let intro = (response.brandIntroDurationMs ?? 0) / 1000
        let tolerance = tolerance(duration)
        let difference = abs(runtime - duration)
        let shifted = difference > tolerance
        guard runtime > 0, manual || !shifted, intro >= 0, intro <= tolerance, intro < runtime,
              (2...limit).contains(response.chapters.count) else { return nil }
        var end = 0.0
        for entry in response.chapters {
            let start = entry.startOffsetMs / 1000
            guard entry.title.utf8.count <= 512, start >= 0, start < runtime, start >= end - 0.001, entry.lengthMs > 0 else { return nil }
            end = start + entry.lengthMs / 1000
        }
        guard abs(runtime - end) <= tolerance, end <= runtime + 0.001 else { return nil }
        // Some editions count the brand intro separately from chapter offsets.
        let shift = response.chapters.first?.startOffsetMs == 0 && end + intro <= runtime + 0.001 ? intro : 0
        let cuts = response.chapters.map {
            let start = $0.startOffsetMs / 1000
            return AudioChapter(start: shifted ? start : (start + shift) * duration / runtime, title: $0.title)
        }
        guard valid(cuts, duration: shifted ? runtime : duration) else { return nil }
        let retained = cuts.filter { $0.start < duration }
        guard retained.count > 1 else { return nil }
        return (retained, difference)
    }
}
