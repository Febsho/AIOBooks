import Foundation

public enum FormatHandoff {
    private static func words(_ text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                     locale: Locale(identifier: "en_US_POSIX"))
            .split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    public static func uniqueItem(title: String, author: String, kind: BookKind,
                                  in library: [LibraryItem]) -> LibraryItem? {
        let name = words(title), writer = words(author)
        guard !name.isEmpty, !writer.isEmpty, !["unknown", "unknown author", "various artists"]
            .contains(writer.joined(separator: " ")) else { return nil }
        let matches = library.filter {
            $0.kind == kind && words($0.title) == name && words($0.author) == writer
        }
        return matches.count == 1 ? matches.first : nil
    }

    public static func counterpart(of item: LibraryItem, in library: [LibraryItem]) -> LibraryItem? {
        guard item.kind == .audio || item.kind == .ebook,
              let other = uniqueItem(title: item.title, author: item.author,
                                     kind: item.kind == .audio ? .ebook : .audio, in: library),
              other.id != item.id else { return nil }
        return other
    }

    public struct Hit: Sendable {
        public let page: Int
        public let seconds: Double
        public let pageFraction: Double

        /// Aim just inside the requested page to avoid oscillating across its boundary.
        public func correction(to target: Int, secondsPerPage: Double) -> Double {
            (Double(target - page) + 0.1 - pageFraction) * secondsPerPage
        }
    }

    // Local sequence alignment. Carry the endpoints in two rolling rows so headings,
    // extra words and page breaks need no special treatment.
    private struct Span {
        var score = 0, matches = 0, first = 0, last = 0, start = 0, end = 0
    }

    @concurrent public static func locate(_ speech: [(String, Double)], at time: Double,
                                         pages: [Int: String]) async throws -> Hit? {
        let tokens = speech.flatMap { text, seconds in words(text).map { ($0, seconds) } }
        guard tokens.count >= 8 else { return nil }
        var candidates: [(hit: Hit, score: Int, distance: Double)] = []
        for (page, text) in pages {
            let printed = words(text)
            var row = Array(repeating: Span(), count: tokens.count + 1)
            var best = Span()
            for (i, word) in printed.enumerated() {
                try Task.checkCancellation()
                var diagonal = Span()
                for j in tokens.indices {
                    let above = row[j + 1]
                    var next = diagonal
                    diagonal = above
                    if word == tokens[j].0 {
                        if next.score == 0 { next.first = j; next.start = i }
                        next.last = j
                        next.end = i
                        next.score += 2
                        next.matches += 1
                    } else {
                        if above.score > next.score { next = above }
                        if row[j].score > next.score { next = row[j] }
                        next.score -= 2
                        if next.score <= 0 { next = Span() }
                    }
                    row[j + 1] = next
                    if next.score > best.score { best = next }
                }
            }
            guard best.matches >= 8, best.score >= 12,
                  best.matches * 3 >= 2 * max(best.last - best.first + 1, best.end - best.start + 1),
                  Set(tokens[best.first...best.last].map(\.0)).count >= 6 else { continue }
            let begin = tokens[best.first].1, finish = tokens[best.last].1
            let anchor = min(finish, max(begin, time))
            let ratio = (anchor - begin) / max(0.01, finish - begin)
            let offset = Double(best.start) + ratio * Double(best.end - best.start)
            let hit = Hit(page: page, seconds: begin, pageFraction: offset / Double(printed.count))
            candidates.append((hit, best.score, abs(anchor - time)))
        }
        // Prefer the passage containing the playhead over a longer adjacent passage.
        guard let best = candidates.min(by: { $0.distance < $1.distance }), best.distance <= 5 else { return nil }
        let nearby = candidates.filter { $0.distance <= best.distance + 1 }.sorted { $0.score > $1.score }
        if nearby.count > 1, nearby[1].score * 5 >= nearby[0].score * 4 { return nil }
        return nearby.first?.hit
    }
}
