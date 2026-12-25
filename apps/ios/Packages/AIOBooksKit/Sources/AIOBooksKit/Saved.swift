import Foundation

public struct SavedState: Codable, Sendable {
    public static let finishedThreshold = 0.98

    public struct Author: Codable, Sendable, Identifiable {
        public let name: String
        public let since: Int64
        public var id: String { name }
    }

    public struct Hidden: Codable, Sendable, Identifiable {
        public let id: String
        public let title: String
        public let author: String
    }

    public struct Finished: Codable, Equatable, Sendable {
        public let key: String
        public let title: String
        public let author: String
        public let kind: BookKind
        public let at: Int64

        public init(key: String, title: String, author: String, kind: BookKind, at: Int64) {
            self.key = key
            self.title = title
            self.author = author
            self.kind = kind
            self.at = at
        }
    }

    public let wishlist: [Book]
    public let authors: [Author]
    public let hidden: [Hidden]
    public let yearGoal: Int
    /// A goal of its own for single formats, and whether manga count chapters or whole series.
    public let goals: [String: Int]?
    public let mangaUnit: String?
    public let finished: [Finished]
    public let ratings: [Rating]?

    public struct Rating: Codable, Equatable, Sendable, Identifiable {
        public let key: String
        public let title: String
        public let author: String
        public let kind: BookKind
        public let stars: Int
        public let at: Int64
        public var id: String { key }
    }

    private static func seriesName(_ title: String) -> String {
        title.replacingOccurrences(of: #"(?i)[\s·,:-]+(?:chapter|ch\.?|vol\.?|volume|band|kapitel)\s*\d.*$"#,
                                   with: "", options: .regularExpression).trimmingCharacters(in: .whitespaces).lowercased()
    }

    /// Titles of one format finished in a year. A whole manga counts once nothing of it among `unread` is left.
    public func finishedCount(kind: BookKind, at date: Date, unread: [LibraryItem] = [],
                              calendar: Calendar = .current) -> Int {
        guard let year = calendar.dateInterval(of: .year, for: date) else { return 0 }
        let rows = finished.filter {
            let time = Date(timeIntervalSince1970: Double($0.at) / 1000)
            return $0.kind == kind && year.start <= time && time < year.end
        }
        guard kind == .manga, mangaUnit == "series" else { return rows.count }
        let open = Set(unread.filter { $0.kind == .manga }.map { Self.seriesName($0.title) })
        return Set(rows.map { Self.seriesName($0.title) }).subtracting(open).count
    }

    public func finishedThisYear(at date: Date, calendar: Calendar = .current) -> Int {
        guard let year = calendar.dateInterval(of: .year, for: date) else { return 0 }
        return finished.count { entry in
            let time = Date(timeIntervalSince1970: Double(entry.at) / 1000)
            return year.start <= time && time < year.end
        }
    }
}

public enum SavedAction: Sendable {
    case get, wish(Book), unwish(String), follow(String), unfollow(String)
    case hide(Book), unhide(String), goal(Int, kind: BookKind? = nil), mangaUnit(String), finish(SavedState.Finished), unfinish(String)
    case rate(key: String, stars: Int, title: String, author: String, kind: BookKind), unrate(String)

    fileprivate var body: JSONObject {
        switch self {
        case .get: ["action": .string("get")]
        case .wish(let book): ["action": .string("wish"), "book": .object(book.catalogFields)]
        case .unwish(let id): ["action": .string("unwish"), "id": .string(id)]
        case .follow(let author): ["action": .string("follow"), "author": .string(author)]
        case .unfollow(let author): ["action": .string("unfollow"), "author": .string(author)]
        case .hide(let book): ["action": .string("hide"), "book": .object(book.catalogFields)]
        case .unhide(let id): ["action": .string("unhide"), "id": .string(id)]
        case .goal(let books, let kind):
            ["action": .string("goal"), "books": .integer(Int64(books))]
                .merging(kind.map { ["kind": .string($0.rawValue)] } ?? [:]) { first, _ in first }
        case .mangaUnit(let unit): ["action": .string("mangaunit"), "unit": .string(unit)]
        case .unfinish(let key): ["action": .string("unfinish"), "key": .string(key)]
        case .unrate(let key): ["action": .string("unrate"), "key": .string(key)]
        case .rate(let key, let stars, let title, let author, let kind):
            ["action": .string("rate"), "key": .string(key), "stars": .integer(Int64(stars)), "title": .string(title),
             "author": .string(author), "kind": .string(kind.rawValue)]
        case .finish(let book):
            ["action": .string("finish"), "key": .string(book.key), "title": .string(book.title),
             "author": .string(book.author), "kind": .string(book.kind.rawValue), "at": .integer(book.at)]
        }
    }
}

extension AIOBooksClient {
    public func saved(_ action: SavedAction = .get, account: String) async throws -> SavedState {
        try await post("/saved", action.body, account: account)
    }

    public func savedNews(account: String) async throws -> [Book] {
        struct News: Decodable { let books: [Book] }
        let response: News = try await post("/saved", ["action": .string("news")], account: account)
        return response.books
    }
}
