import AIOBooksKit
import AVFoundation
import CryptoKit
import Foundation

struct ChapterCache: Codable, Sendable {
  let cuts: [AudioChapter]
  let source: String
  let manual: Bool

  static func file(_ item: LibraryItem, account: String, tracks: [AudioTrack]) -> URL {
    let identity = [account, item.id, item.title, item.author, item.language ?? ""] + item.files.map(\.name)
      + tracks.map { String($0.duration) }
    let key = SHA256.hash(data: Data(identity.joined(separator: "\0").utf8))
      .map { String(format: "%02x", $0) }.joined()
    return URL.applicationSupportDirectory.appending(path: "Chapters-v2").appending(path: key)
  }

  static func read(_ file: URL) -> Self? {
    guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
    defer { try? handle.close() }
    guard let data = try? handle.read(upToCount: BookChapters.byteLimit * 2),
          let result = try? JSONDecoder().decode(Self.self, from: data),
          result.manual || !result.cuts.isEmpty else { return nil }
    return result
  }

  func save(to file: URL) {
    guard !Task.isCancelled else { return }
    try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? JSONEncoder().encode(self).write(to: file, options: .atomic)
  }
}

enum ChapterLookup {
  static let preference = "aio.onlineChapters"
  static var enabled: Bool { UserDefaults.standard.object(forKey: preference) as? Bool ?? true }

  @MainActor
  static func embedded(in asset: AVAsset) async throws -> [AudioChapter] {
    let groups = try await asset.loadChapterMetadataGroups(bestMatchingPreferredLanguages: Locale.preferredLanguages)
    guard groups.count <= BookChapters.limit else { return [] }
    var cuts = [AudioChapter]()
    for group in groups {
      try Task.checkCancellation()
      let title = group.items.first { $0.commonKey == .commonKeyTitle }
      let name = try? await title?.load(.stringValue)
      cuts.append(.init(start: group.timeRange.start.seconds, title: name ?? ""))
    }
    return cuts
  }

  typealias Edition = BookChapters.Edition
  private static let session: URLSession = {
    let config = URLSessionConfiguration.ephemeral
    config.urlCache = nil
    config.httpCookieStorage = nil
    config.urlCredentialStorage = nil
    config.timeoutIntervalForResource = 10
    return URLSession(configuration: config)
  }()

  static func search(_ query: String, store: BookChapters.Store, author: String? = nil) async throws -> [Edition] {
    guard !query.isEmpty, query.utf8.count <= 1024 else { return [] }
    var url = URLComponents(string: "https://api.audible.\(store.rawValue)/1.0/catalog/products")!
    var items = [URLQueryItem(name: author == nil ? "keywords" : "title", value: query)]
    if let author { items.append(.init(name: "author", value: author)) }
    url.queryItems = items + [
      .init(name: "num_results", value: "10"),
      .init(name: "response_groups", value: "product_desc,product_attrs,contributors")
    ]
    guard let endpoint = url.url else { throw URLError(.badURL) }
    return try BookChapters.editions(await fetch(endpoint), store: store)
  }

  static func chapters(_ edition: Edition, duration: Double, manual: Bool) async throws -> (ChapterCache, Double) {
    let url = URL(string: "https://api.audnex.us/books/\(edition.asin)/chapters?region=\(edition.store.region)")!
    guard let result = try BookChapters.parse(await fetch(url), duration: duration, edition: edition, manual: manual)
    else { throw URLError(.cannotParseResponse) }
    let label = [edition.title, edition.narrator].filter { !$0.isEmpty }.joined(separator: ", ")
    let warning = result.difference > BookChapters.tolerance(duration) ? "\nChapters may be shifted." : ""
    return (ChapterCache(cuts: result.cuts, source: "Official chapters · " + label + warning, manual: manual),
            result.difference)
  }

  static func online(title: String, author: String, duration: Double, language: String?) async -> ChapterCache? {
    guard BookChapters.searchable(title: title, author: author) else { return nil }
    let name = BookChapters.mainTitle(title)
    let stores: [BookChapters.Store] = BookChapters.languageCode(language) == "de" ? [.de, .com] : [.com, .de]
    var best: (ChapterCache, Double)?
    var seen = Set<String>()
    for store in stores {
      for keywords in [false, true] {
        guard !Task.isCancelled, enabled else { return nil }
        let query = keywords ? name + " " + author : name
        guard let results = try? await search(query, store: store, author: keywords ? nil : author) else { continue }
        let matches = BookChapters.matches(results, title: title, author: author, duration: duration, language: language)
        for edition in matches where seen.insert(edition.id).inserted {
          guard let result = try? await chapters(edition, duration: duration, manual: false),
                result.1 < (best?.1 ?? .infinity) else { continue }
          best = result
          if result.1 == 0 { return result.0 }
        }
        if !matches.isEmpty { break }
      }
    }
    return best?.0
  }

  private static func fetch(_ url: URL) async throws -> Data {
    try Task.checkCancellation()
    guard enabled else { throw CancellationError() }
    let (bytes, response) = try await session.bytes(from: url)
    defer { bytes.task.cancel() }
    guard (response as? HTTPURLResponse)?.statusCode == 200,
          response.expectedContentLength <= BookChapters.byteLimit else { throw URLError(.badServerResponse) }
    var data = Data()
    for try await byte in bytes {
      guard data.count < BookChapters.byteLimit else { throw URLError(.dataLengthExceedsMaximum) }
      data.append(byte)
    }
    return data
  }
}
