import Foundation

/// Reading order and similar titles of one work, as the server knows them.
public struct RelatedTitles: Decodable, Sendable {
    public struct Work: Decodable, Sendable {
        public let title: String
        public let number: Double?
        public let label: String
        public let book: Book?

        private enum CodingKeys: String, CodingKey { case title, number, label, book }

        public init(from decoder: any Decoder) throws {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            book = try? fields.decode(Book.self, forKey: .book)
            title = (try? fields.decode(String.self, forKey: .title)) ?? book?.title ?? ""
            number = (try? fields.decode(Double.self, forKey: .number))
                ?? (try? fields.decode(String.self, forKey: .number)).flatMap(Double.init)
            label = (try? fields.decode(String.self, forKey: .label)) ?? ""
        }
    }

    public struct Group: Decodable, Sendable {
        public let name: String
        public let works: [Work]

        private enum CodingKeys: String, CodingKey { case name, works }

        public init(from decoder: any Decoder) throws {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            name = (try? fields.decode(String.self, forKey: .name)) ?? ""
            works = fields.lossyArray(Work.self, forKey: .works).filter { !$0.title.isEmpty }
        }
    }

    public let order: [Group]
    public let similar: [Book]
    public let source: String

    private enum CodingKeys: String, CodingKey { case order, similar, source }

    public init(from decoder: any Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        order = fields.lossyArray(Group.self, forKey: .order).filter { !$0.works.isEmpty }
        similar = fields.lossyArray(Book.self, forKey: .similar).filter { !$0.title.isEmpty }
        source = (try? fields.decode(String.self, forKey: .source)) ?? ""
    }
}

private struct Lossy<Value: Decodable>: Decodable {
    let value: Value?
    init(from decoder: any Decoder) throws { value = try? Value(from: decoder) }
}

extension KeyedDecodingContainer {
    /// Skips single entries that cannot be read, so one odd row does not hide the rest.
    func lossyArray<Value: Decodable>(_ type: Value.Type, forKey key: Key) -> [Value] {
        ((try? decode([Lossy<Value>].self, forKey: key)) ?? []).compactMap(\.value)
    }
}

public extension AIOBooksClient {
    func related(id: String? = nil, title: String, author: String, kind: BookKind,
                 series: String? = nil, subjects: [String] = []) async throws -> RelatedTitles {
        var body: JSONObject = ["title": .string(title), "author": .string(author), "kind": .string(kind.rawValue)]
        if let id, !id.isEmpty { body["id"] = .string(id) }
        if let series, !series.isEmpty { body["series"] = .string(series) }
        if !subjects.isEmpty { body["subjects"] = .array(subjects.prefix(12).map(JSONValue.string)) }
        return try await post("/related", body)
    }
}
