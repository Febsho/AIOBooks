import Foundation

public struct ReadingCoverage: Codable, Equatable, Sendable {
    private static let resolution = 1_000_000
    private var ranges: [Int: IndexSet] = [:]
    private var counts: [Int: Int] = [:]

    public init() {}

    public func uncountedFiles(in files: Int) -> [Int] {
        (0..<max(0, files)).filter { counts[$0] == nil }
    }

    public mutating func learn(file: Int, pages: Int) {
        guard file >= 0, (1...100_000).contains(pages) else { return }
        counts[file] = pages
    }

    public mutating func see(file: Int, count: Int, pages seen: [Int], files: Int, turned: Bool) -> Bool {
        guard (0..<max(0, files)).contains(file), (1...100_000).contains(count) else { return false }
        learn(file: file, pages: count)
        // Normalize within each file so a resize or font change does not lose covered text.
        for page in seen where (0..<count).contains(page) {
            let start = page * Self.resolution / count
            let end = (page + 1) * Self.resolution / count
            ranges[file, default: IndexSet()].insert(integersIn: start..<end)
        }
        guard turned, file == files - 1, seen.contains(count - 1), uncountedFiles(in: files).isEmpty else { return false }
        let total = (0..<files).reduce(0) { $0 + counts[$1, default: 0] }
        let covered = (0..<files).reduce(0.0) { sum, index in
            sum + Double(ranges[index]?.count ?? 0) * Double(counts[index, default: 0]) / Double(Self.resolution)
        }
        return total < 5 || covered / Double(total) >= 0.6 - 0.000001
    }
}

public struct ListeningCoverage: Codable, Equatable, Sendable {
    private var tracks: [Int: [Range<Double>]] = [:]

    public init() {}

    public mutating func hear(file: Int, from: Double, to: Double) {
        guard from.isFinite, to.isFinite, from >= 0, to > from else { return }
        let ranges = (tracks[file, default: []] + [from..<to]).sorted { $0.lowerBound < $1.lowerBound }
        var merged: [Range<Double>] = []
        for range in ranges {
            if let last = merged.last, range.lowerBound <= last.upperBound {
                merged[merged.count - 1] = last.lowerBound..<max(last.upperBound, range.upperBound)
            } else { merged.append(range) }
        }
        tracks[file] = merged
    }

    public func finished(duration: Double, naturalEnd: Bool) -> Bool {
        guard naturalEnd, duration.isFinite, duration > 0 else { return false }
        let heard = tracks.values.flatMap { $0 }.reduce(0.0) { $0 + $1.upperBound - $1.lowerBound }
        return heard >= duration * 0.5
    }
}
