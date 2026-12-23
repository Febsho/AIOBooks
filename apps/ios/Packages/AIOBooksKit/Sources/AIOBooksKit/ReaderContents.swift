import Compression
import Foundation

public struct ReaderContents: Sendable {
    public var starts: [Int: String] = [:]
    public var titles: Set<String> = []
    public init() {}

    public func heading(_ text: String) -> String? {
        for line in text.prefix(400).split(whereSeparator: \.isNewline).prefix(4) {
            let title = line.trimmingCharacters(in: .whitespaces)
            guard !title.isEmpty, title.count <= 100 else { continue }
            if titles.contains(title.lowercased())
                || title.range(
                    of:
                        #"(?i)^(?:(?:chapter|part|book|volume|kapitel|teil|chapitre|cap[ií]tulo|ch\.)\s+(?:\d+|[ivxlcdm]+|one|two|three|four|five|six|seven|eight|nine|ten)\b|prologue$|epilogue$|第.{1,8}[章話巻])"#,
                    options: .regularExpression) != nil
            {
                return title
            }
        }
        return nil
    }

    public static func fileChapter(_ name: String) -> String? {
        let match = name.range(
            of: #"(?i)(?:^|[ _.-])(?:c|ch|chapter|kapitel|vol)\.?[ _-]*\d+(?:\.\d+)?"#,
            options: .regularExpression)
        return match.map { String(name[$0]).trimmingCharacters(in: CharacterSet(charactersIn: " ._-")) }
    }

    mutating func comic(_ paths: [String], count: Int) {
        let pages = paths.filter {
            !$0.hasPrefix("__MACOSX/") && !($0 as NSString).lastPathComponent.hasPrefix(".")
                && ["jpg", "jpeg", "png", "webp"].contains(($0 as NSString).pathExtension.lowercased())
        }.sorted { $0.compare($1, options: [.numeric, .caseInsensitive, .widthInsensitive]) == .orderedAscending }
        guard pages.count == count else { return }
        var previous = ""
        for (index, path) in pages.enumerated() {
            let name = path as NSString
            let folder = (name.deletingLastPathComponent as NSString).lastPathComponent
            let file = name.lastPathComponent
            let label = Self.fileChapter(file) ?? folder
            let key = name.deletingLastPathComponent + "/" + label
            if !label.isEmpty, key != previous { starts[index] = label }
            previous = key
        }
    }

    // Only the central directory and the small navigation entry are needed.
    public static func archive(client: AIOBooksClient, path: String, comic: Bool, count: Int) async throws -> Self
    {
        try await archive(comic: comic, count: count) { range in
            try Task.checkCancellation()
            return try await client.resource(path, range: "bytes=" + range).data
        }
    }

    static func archive(comic: Bool, count: Int, read: @Sendable (String) async throws -> Data) async throws
        -> Self
    {
        var result = Self()
        let tail = try await read("-65557")
        guard let end = tail.range(of: Data([80, 75, 5, 6]), options: .backwards)?.lowerBound else {
            return result
        }
        let length = try tail.number(end + 12, 4)
        let offset = try tail.number(end + 16, 4)
        guard (1...8_000_000).contains(length) else { return result }
        let directory = try await read("\(offset)-\(offset+length-1)")
        var i = 0
        var paths = [String]()
        var entries = [String: Int]()
        while i < directory.count, paths.count <= 110_000 {
            guard try directory.number(i, 4) == 0x0201_4b50 else { return result }
            let size = try directory.number(i + 28, 2)
            let next = i + 46 + size
            guard next <= directory.count else { return result }
            let name = String(decoding: directory[i + 46..<next], as: UTF8.self)
            paths.append(name)
            let base = (name as NSString).lastPathComponent.lowercased()
            if comic
                ? base == "comicinfo.xml"
                : ["opf", "xhtml", "html", "ncx"].contains((base as NSString).pathExtension)
            {
                entries[base] = i
            }
            i = try next + directory.number(i + 30, 2) + directory.number(i + 32, 2)
        }
        if comic { result.comic(paths, count: count) }
        func parse(_ p: Int) async throws -> NavigationXML? {
            let start = try directory.number(p + 42, 4)
            let size = try directory.number(p + 20, 4)
            let raw = try directory.number(p + 24, 4)
            let method = try directory.number(p + 10, 2)
            guard (1...1_000_000).contains(size), (1...2_000_000).contains(raw) else { return nil }
            let header = try await read("\(start)-\(start+29)")
            let dataStart = try start + 30 + header.number(26, 2) + header.number(28, 2)
            let data = try await read("\(dataStart)-\(dataStart+size-1)")
            guard data.count == size else { return nil }
            var xml = data
            if method == 8 {
                var output = [UInt8](repeating: 0, count: raw)
                let written = data.withUnsafeBytes { bytes in
                    compression_decode_buffer(
                        &output, raw, bytes.bindMemory(to: UInt8.self).baseAddress!, size, nil, COMPRESSION_ZLIB)
                }
                guard written == raw else { return nil }
                xml = Data(output)
            }
            let parser = XMLParser(data: xml)
            let delegate = NavigationXML(count: count)
            parser.shouldProcessNamespaces = true
            parser.delegate = delegate
            return parser.parse() ? delegate : nil
        }
        var name = "comicinfo.xml"
        if !comic {
            let keys = entries.keys.sorted()
            name = keys.first { $0.hasSuffix(".ncx") } ?? "nav.xhtml"
            if let opf = keys.first(where: { $0.hasSuffix(".opf") }), let p = entries[opf],
                let nav = try await parse(p)?.nav, entries[nav] != nil
            {
                name = nav
            } else if let fallback = ["nav.xhtml", "toc.xhtml", "nav.html", "toc.html"].first(where: {
                entries[$0] != nil
            }) {
                name = fallback
            }
        }
        if let p = entries[name], let delegate = try await parse(p) {
            result.starts.merge(delegate.bookmarks) { _, bookmark in bookmark }
            result.titles = delegate.titles
        }
        return result
    }
}

extension Data {
    fileprivate func number(_ start: Int, _ size: Int) throws -> Int {
        guard start + size <= count else { throw ClientError.invalidResponse }
        return self[start..<start + size].reversed().reduce(0) { ($0 << 8) | Int($1) }
    }
}

private final class NavigationXML: NSObject, XMLParserDelegate {
    let count: Int
    var bookmarks = [Int: String](), titles = Set<String>()
    var label: String?
    var nav: String?
    init(count: Int) { self.count = count }
    func parser(
        _ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
        qualifiedName: String?, attributes attrs: [String: String]
    ) {
        if name == "item", attrs["properties"]?.split(separator: " ").contains("nav") == true,
            let href = attrs["href"]
        {
            nav = (href as NSString).lastPathComponent.lowercased()
        }
        if name == "Page", let page = Int(attrs["Image"] ?? ""), (0..<count).contains(page),
            let title = attrs["Bookmark"], !title.isEmpty
        {
            bookmarks[page] = title
        }
        if name == "a" || name == "text" { label = "" }
    }
    func parser(_ parser: XMLParser, foundCharacters string: String) { label?.append(string) }
    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        if name == "a" || name == "text" {
            if let title = label?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
                titles.insert(title.lowercased())
            }
            label = nil
        }
    }
}
