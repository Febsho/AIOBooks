import Foundation

/// The identity shared by all versions of a work, and by the ownership and finished lists.
public enum WorkKey {
    public static func normalized(_ value: String) -> String {
        value.precomposedStringWithCompatibilityMapping
            .folding(options: .caseInsensitive, locale: Locale(identifier: "en_US_POSIX"))
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    public static func key(title: String, author: String) -> String {
        [title, author].map {
            normalized($0).replacingOccurrences(of: "|", with: " ").split(separator: " ").joined(separator: " ")
        }.joined(separator: "|")
    }

    /// Whether two author lines can name the same person. An empty one says nothing against it, and
    /// "Miura Kentaro" is "Kentaro Miura".
    public static func sameAuthor(_ a: String, _ b: String) -> Bool {
        func people(_ line: String) -> Set<String> {
            Set(line.split(separator: ",").map {
                CollectionRule.words(String($0)).split(separator: " ").sorted().joined(separator: " ")
            }.filter { !$0.isEmpty })
        }
        let first = people(a), second = people(b)
        if first.isEmpty || second.isEmpty || !first.isDisjoint(with: second) { return true }
        // "Miura, Kentaro"
        return CollectionRule.words(a).split(separator: " ").sorted() == CollectionRule.words(b).split(separator: " ").sorted()
    }

    public static func key(_ item: LibraryItem) -> String {
        item.kind.rawValue + "|" + key(title: item.title, author: item.author)
    }
}

/// One title of the library with all its versions.
public struct LibraryWork: Sendable, Identifiable {
    public let key: String
    public let versions: [LibraryItem]
    public var id: String { key }

    public init(key: String, versions: [LibraryItem]) {
        self.key = key
        self.versions = versions
    }

    /// Items with the same kind, title and author, in the order in which they first appear.
    public static func group(_ library: [LibraryItem]) -> [LibraryWork] {
        var order: [String] = []
        var versions: [String: [LibraryItem]] = [:]
        for item in library {
            // Nothing says that two files without a title are the same work.
            let key = WorkKey.normalized(item.title).isEmpty ? item.kind.rawValue + "||" + item.id : WorkKey.key(item)
            if versions[key] == nil { order.append(key) }
            versions[key, default: []].append(item)
        }
        return order.map { LibraryWork(key: $0, versions: versions[$0] ?? []) }
    }

    /// The version to open: the chosen one, else the newest progress, else the newest addition.
    public func current(chosen: String?, positions: [String: Position],
                        available: (LibraryItem) -> Bool = { _ in true }) -> LibraryItem? {
        let candidates = versions.filter(available)
        if let chosen, let item = candidates.first(where: { $0.id == chosen }) { return item }
        func opened(_ item: LibraryItem) -> Int64 {
            guard let mark = positions[item.id], mark.reset != true else { return 0 }
            return mark.at
        }
        return candidates.enumerated().max {
            (opened($0.element), $0.element.addedAt, -$0.offset) < (opened($1.element), $1.element.addedAt, -$1.offset)
        }?.element
    }
}

public extension LibraryItem {
    /// Milliseconds. Older servers and saved lists count in seconds.
    var addedAt: Int64 { added > 0 && added < 100_000_000_000 ? added * 1000 : added }
}
