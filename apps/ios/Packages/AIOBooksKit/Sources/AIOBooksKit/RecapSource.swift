public enum RecapSource {
    public static let byteLimit = 18_000

    /// Use the leading page even for a spread. Keep the newest text when the budget runs out.
    public static func pages(through page: Int) -> [Int] {
        guard page >= 0 else { return [] }
        return Array((max(0, page - 23)...page).reversed())
    }

    /// Bound UTF-8 bytes conservatively for multilingual inputs, including on iOS 26.0.
    public static func chunks(newestFirst pages: [String]) -> [String] {
        let bytes = pages.reversed().joined(separator: "\n").utf8.suffix(byteLimit)
            .drop(while: { $0 & 0xC0 == 0x80 })
        var chunks = [String]()
        var chunk = ""
        for scalar in String(decoding: bytes, as: UTF8.self).unicodeScalars {
            if chunk.utf8.count + scalar.utf8.count > 3000 {
                chunks.append(chunk)
                chunk = ""
            }
            chunk.unicodeScalars.append(scalar)
        }
        if !chunk.isEmpty { chunks.append(chunk) }
        return chunks
    }
}
