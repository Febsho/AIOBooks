import Foundation

public struct AuthorCatalog: Decodable, Sendable {
    public let name: String
    public let books: [Entry]
    public let about: About?

    public struct About: Decodable, Sendable {
        public let image: String
        public let description: String
        public let url: String

        private enum CodingKeys: String, CodingKey { case image, description, url }
        public init(from decoder: any Decoder) throws {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            image = (try? fields.decode(String.self, forKey: .image)) ?? ""
            description = (try? fields.decode(String.self, forKey: .description)) ?? ""
            url = (try? fields.decode(String.self, forKey: .url)) ?? ""
        }
    }

    private enum CodingKeys: String, CodingKey { case name, books, about }
    public init(from decoder: any Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        name = (try? fields.decode(String.self, forKey: .name)) ?? ""
        books = fields.lossyArray(Entry.self, forKey: .books)
        about = try? fields.decode(About.self, forKey: .about)
    }

    public struct Entry: Decodable, Identifiable, Sendable {
        public let book: Book
        public let released: String?
        public let series: String?
        public let number: Double?
        public let votes: Int
        public var id: String { book.id }

        private enum CodingKeys: String, CodingKey { case released, series, number, votes }
        public init(from decoder: any Decoder) throws {
            book = try Book(from: decoder)
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            released = try? fields.decode(String.self, forKey: .released)
            series = try? fields.decode(String.self, forKey: .series)
            number = (try? fields.decode(Double.self, forKey: .number))
                ?? (try? fields.decode(String.self, forKey: .number)).flatMap(Double.init)
            votes = (try? fields.decode(Int.self, forKey: .votes)) ?? 0
        }
    }
}

public struct BookSearch: Decodable, Sendable {
    public struct Hit: Decodable, Equatable, Sendable {
        public let page: Int
        public let before: String
        public let match: String
        public let after: String
    }

    public let hits: [Hit]
    public let more: Bool

    public static func matches(_ query: String, in text: String, page: Int, limit: Int = 50) -> [Hit] {
        let query = query.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !query.isEmpty, limit > 0 else { return [] }
        let text = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        var results: [Hit] = []
        var start = text.startIndex
        while results.count < limit, start < text.endIndex,
              let found = text.range(of: query, options: [.caseInsensitive, .diacriticInsensitive],
                                     range: start..<text.endIndex) {
            results.append(Hit(page: page, before: String(text[..<found.lowerBound].suffix(55)),
                               match: String(text[found]), after: String(text[found.upperBound...].prefix(55))))
            start = found.upperBound
        }
        return results
    }
}

public struct ReaderChapter: Codable, Sendable {
    public let page: Int
    public let title: String
    public let level: Int
}

public enum TranslatedPage: Sendable {
    case preparing(Double)
    case ready(ReaderPage, source: String, translated: Bool)
}

public extension AIOBooksClient {
    func author(name: String, language: String? = nil, kind: BookKind? = nil) async throws -> AuthorCatalog {
        var body: JSONObject = ["name": .string(String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200)))]
        if let language, !language.isEmpty { body["lang"] = .string(language) }
        if let kind { body["kind"] = .string(kind.rawValue) }
        return try await post("/author", body)
    }

    func searchBook(itemID: String, file: Int, query: String, layout: String?) async throws -> BookSearch {
        let query = URLQueryItem(name: "q", value: String(query.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(100)))
        return try await readerService(itemID, file, ["search"], query: [query], layout: layout)
    }

    func readerContents(itemID: String, file: Int, layout: String?, allowsCellular: Bool = true) async throws -> [ReaderChapter] {
        struct Contents: Decodable { let chapters: [ReaderChapter] }
        let result: Contents = try await readerService(itemID, file, ["contents"], query: [], layout: layout, allowsCellular: allowsCellular)
        return result.chapters
    }

    func translatedPage(itemID: String, file: Int, page: Int, language: String,
                        options: ReaderOptions) async throws -> TranslatedPage {
        struct Preparing: Decodable { let preparing: Double }
        struct Status: Decodable { let source: String?; let translated: Bool }
        var query = [URLQueryItem(name: "lang", value: language)]
        if let width = options.width { query.append(.init(name: "w", value: String(width))) }
        if let layout = options.layout { query.append(.init(name: "layout", value: layout)) }
        let result = try await resource(endpoint(["reader", itemID, String(file), String(page), "translated"], query: query))
        if result.response.statusCode == 202 {
            return .preparing(try decode(Preparing.self, result.data).preparing)
        }
        let status = try decode(Status.self, result.data)
        return .ready(try decode(ReaderPage.self, result.data), source: status.source ?? "", translated: status.translated)
    }

    private func readerService<Value: Decodable>(_ item: String, _ file: Int, _ tail: [String],
                                                  query: [URLQueryItem], layout: String?, allowsCellular: Bool = true) async throws -> Value {
        let query = query + (layout.map { [URLQueryItem(name: "layout", value: $0)] } ?? [])
        let result = try await resource(endpoint(["reader", item, String(file)] + tail, query: query), allowsCellular: allowsCellular)
        return try decode(Value.self, result.data)
    }
}
