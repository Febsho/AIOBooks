import Foundation

public extension ReaderPage {
    /// Decodes the inline image. Relative image paths can go through AIOBooksClient.resource.
    var inlineImage: Data? {
        guard image.hasPrefix("data:image/"), let comma = image.firstIndex(of: ","),
              image[..<comma].hasSuffix(";base64") else { return nil }
        return Data(base64Encoded: String(image[image.index(after: comma)...]))
    }
}

public enum ReaderProgress {
    public static func resumeFile(_ mark: Position, files: Int) -> Int {
        guard files > 0, mark.reset != true else { return 0 }
        if mark.value?.isFinite == true { return (0..<files).contains(mark.file) ? mark.file : 0 }
        return max(0, Int(ceil(fraction(mark.done) * Double(files))) - 1)
    }

    public static func resumePage(_ mark: Position, file: Int, files: Int, count: Int) -> Int {
        guard count > 0, mark.reset != true else { return 0 }
        if let page = mark.value, page.isFinite, mark.count == nil || mark.count == 0 || mark.count == count {
            return Int(min(Double(count - 1), max(0, page)))
        }
        let inside = fraction(fraction(mark.done) * Double(files) - Double(file))
        return max(0, Int((inside * Double(count)).rounded()) - 1)
    }

    public static func position(file: Int, files: Int, page: Int, count: Int, viewed: Int = 1) -> Position {
        let end = Double(page) + Double(max(1, viewed))
        let inside = fraction(end / Double(max(1, count)))
        return Position(done: fraction((Double(file) + inside) / Double(max(1, files))),
                        file: file, fileDone: inside >= 0.95, value: Double(page), count: count)
    }

    private static func fraction(_ value: Double) -> Double {
        value.isFinite ? min(1, max(0, value)) : 0
    }
}
