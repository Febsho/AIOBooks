/// Normalized coordinates, measured from the top left.
public struct ComicPanel: Sendable, Equatable {
    public let x, y, width, height: Double
}

public enum PanelDetector {
    /// A tightly packed, top-down grayscale thumbnail. Empty means show the entire page.
    public static func panels(_ pixels: [UInt8], width: Int, height: Int, rtl: Bool) -> [ComicPanel] {
        guard (64...1024).contains(width), (64...1024).contains(height),
              pixels.count == width * height else { return [] }
        var result: [ComicPanel] = []

        // Prefer complete rows. Within each row split at continuous white gutters.
        func scan(_ xs: Range<Int>, _ ys: Range<Int>, depth: Int) -> Bool {
            guard depth < 8, result.count < 16 else { return false }
            var rows = Array(repeating: 0, count: height)
            var columns = Array(repeating: 0, count: width)
            var ink = 0
            for y in ys {
                for x in xs where pixels[y * width + x] < 235 {
                    columns[x] += 1
                    rows[y] += 1
                    ink += 1
                }
            }
            func bounds(_ lines: [Int], _ length: Int) -> Range<Int>? {
                let marked = { (n: Int) in n * 100 > length }
                guard let first = lines.firstIndex(where: marked),
                      let last = lines.lastIndex(where: marked) else { return nil }
                return first..<(last + 1)
            }
            // Page numbers, titles and specks are skipped; they are not panels.
            guard let x = bounds(columns, ys.count), let y = bounds(rows, xs.count),
                  x.count >= width / 8, y.count >= height / 10,
                  ink * 50 >= x.count * y.count else { return true }

            // Scans are rarely perfectly white, so a gutter may hold a few dark pixels.
            func split(_ lines: [Int], _ range: Range<Int>, _ length: Int) -> Int? {
                var run = 0
                let minimum = max(2, lines.count / 120)
                for i in range {
                    run = lines[i] * 200 <= length ? run + 1 : 0
                    if run == minimum { return i }
                }
                return nil
            }
            if let cut = split(rows, y, x.count) {
                return scan(x, y.lowerBound..<cut, depth: depth + 1)
                    && scan(x, cut..<y.upperBound, depth: depth + 1)
            }
            if let cut = split(columns, x, y.count) {
                let left = x.lowerBound..<cut, right = cut..<x.upperBound
                return scan(rtl ? right : left, y, depth: depth + 1)
                    && scan(rtl ? left : right, y, depth: depth + 1)
            }
            // A frame around the whole area hides the gutters inside it: look within the frame once.
            func dark(_ xs: Range<Int>, _ ys: Range<Int>) -> Bool {
                var count = 0
                for y in ys { for x in xs where pixels[y * width + x] < 235 { count += 1 } }
                return count * 5 >= xs.count * ys.count * 4
            }
            var inner = (x: x, y: y)
            while inner.x.count > width / 4, inner.y.count > height / 4,
                  dark(inner.x, inner.y.lowerBound..<inner.y.lowerBound + 1),
                  dark(inner.x, inner.y.upperBound - 1..<inner.y.upperBound),
                  dark(inner.x.lowerBound..<inner.x.lowerBound + 1, inner.y),
                  dark(inner.x.upperBound - 1..<inner.x.upperBound, inner.y) {
                inner = (inner.x.dropFirst().dropLast(), inner.y.dropFirst().dropLast())
            }
            if inner.x != x {
                let count = result.count
                if scan(inner.x, inner.y, depth: depth + 1), result.count >= count + 2 { return true }
                result.removeSubrange(count...)
            }
            result.append(ComicPanel(x: Double(x.lowerBound) / Double(width),
                                     y: Double(y.lowerBound) / Double(height),
                                     width: Double(x.count) / Double(width),
                                     height: Double(y.count) / Double(height)))
            return true
        }
        guard scan(0..<width, 0..<height, depth: 0), result.count >= 2 else { return [] }
        return result
    }
}
