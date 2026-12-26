import AIOBooksKit
import Foundation

struct CatalogReleaseRow: Identifiable {
  let release: Release?
  let orbit: Orbit?
  let isChapter: Bool

  init(_ result: SearchResult) {
    switch result {
    case .release(let release): self.release = release; orbit = nil
    case .library(let item): release = nil; orbit = item
    }
    isChapter = false
  }

  init(chapter: Release) {
    release = chapter
    orbit = nil
    isChapter = true
  }

  var id: String { release.map { "release/" + $0.id } ?? "orbit/\(orbit?.orbit ?? 0)" }
  var title: String { release?.title ?? orbit?.title ?? "" }
  var displayTitle: String {
    release?.display?.name ?? [title, release?.label ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
  }
  var source: String { release?.source ?? orbit?.source ?? "" }
  /// Where the post comes from, as the filter and the card name it.
  var origin: String { release?.display?.source ?? source }
  var language: String? { release?.lang ?? orbit?.lang }
  var number: String? { release?.chapterNumber ?? orbit?.chapterNumber }
  var size: Int64 { release?.size ?? orbit?.size ?? 0 }
  var match: Match? { release?.match ?? orbit?.match }
  var status: String { isChapter ? "chapter" : match?.status ?? "" }
  var trusted: Bool { ["confirmed", "plausible", "title", "edition", "library", "chapter"].contains(status) }

  var format: String {
    isChapter ? "CBZ" : Self.match(title, #"\b(m4b|mp3|m4a|flac|opus|epub|pdf|mobi|azw3|cbz|cbr)\b"#)
  }

  var quality: String {
    isChapter ? "" : Self.match(title, #"\b(320\s?kbps|256\s?kbps|192\s?kbps|128\s?kbps|64\s?kbps|lossless|hi.?res|retail|abridged|unabridged|1080p|4k)\b"#)
  }

  var evidence: String {
    let issues = match?.issues.joined(separator: " · ") ?? ""
    switch status {
    case "chapter":
      let group = release?.group != language ? release?.group : nil
      let pages = release?.pages.flatMap { $0 > 0 ? "\($0) pages" : nil }
      return ["Source", group, pages].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    case "confirmed": return "Author and year match"
    case "plausible": return "Author matches · Year unverified"
    case "edition": return "Check edition · " + issues
    case "title": return "Title matches · " + issues
    case "library": return "In your library"
    default: return "Uncertain · " + issues
    }
  }

  var summary: String {
    [source, CatalogLanguages.name(language) ?? "", format, quality,
     size > 0 ? String(format: "%.2f GB", Double(size) / 1_073_741_824) : ""]
      .filter { !$0.isEmpty }.joined(separator: " · ")
  }

  private static func match(_ title: String, _ pattern: String) -> String {
    title.range(of: pattern, options: [.regularExpression, .caseInsensitive])
      .map { title[$0].uppercased() } ?? "Unknown"
  }
}

enum LastCatalogSource {
  static func fingerprint(_ release: Release) -> String {
    [release.source, release.title, String(release.size), release.lang ?? "", release.chapterNumber ?? ""]
      .joined(separator: "\u{1e}")
  }

  static func load(account: String, catalogID: String) -> String? {
    UserDefaults.standard.string(forKey: key(account, catalogID))
  }

  static func save(_ fingerprint: String, account: String, catalogID: String) {
    UserDefaults.standard.set(fingerprint, forKey: key(account, catalogID))
  }

  static func switching(account: String, catalogID: String, release: Release, owned: Bool) -> Bool {
    guard owned, let last = load(account: account, catalogID: catalogID) else { return false }
    return last != fingerprint(release)
  }

  private static func key(_ account: String, _ catalogID: String) -> String {
    "aio.lastSource." + account + "." + catalogID
  }
}

struct CatalogReviewRequest: Identifiable {
  let release: Release
  let isChapter: Bool
  let language: String
  let origin: String
  /// The server said that the title is in the library already.
  var another = false
  let id = UUID()
}

@MainActor @Observable final class CatalogSourceState {
  private struct Feed: Sendable {
    let entry: AidokuEntry
    let offset: Int
  }

  private(set) var rows: [CatalogReleaseRow] = []
  private var rowIDs: Set<String> = []
  private(set) var searching = true
  private(set) var loadingMore = false
  private(set) var warnings: [String] = []
  private var moreFeeds: [Feed] = []
  private var sourceRevision = UUID()

  private(set) var menuBusy = true
  /// Sources with thousands of chapters answer page by page; the page stops waiting visibly before that.
  private(set) var menuSlow = false
  private(set) var menuWarnings: [String] = []
  private(set) var specials: [CatalogReleaseRow] = []
  private var specialKeys: Set<String> = []
  private var hosted: Set<String> = []
  private var known: Set<String> = []
  private var menuRevision = UUID()

  var hasMore: Bool { !moreFeeds.isEmpty }
  var busy: Bool { searching || loadingMore }

  func chapterNumbers(newest: Bool) -> [String] {
    var numbers = known.union(hosted)
    let last = numbers.compactMap { Double($0) }.filter { $0 <= 5000 }.max().map { Int($0) } ?? 0
    if last > 0 { numbers.formUnion((1...last).map(String.init)) }
    return numbers.sorted { lhs, rhs in
      let first = Double(lhs) ?? 0
      let second = Double(rhs) ?? 0
      return newest ? first > second : first < second
    }
  }

  func chapterMissing(_ number: String) -> Bool {
    !menuBusy && !hosted.isEmpty && !hosted.contains(number)
  }

  func find(book: Book, language: String, chapter: String, model: AppModel) async {
    let revision = UUID()
    sourceRevision = revision
    rows.removeAll()
    rowIDs.removeAll()
    warnings.removeAll()
    moreFeeds.removeAll()
    searching = true
    loadingMore = false
    defer { if sourceRevision == revision { searching = false } }

    let sourceKind: BookKind = book.kind == .manga ? .comic : book.kind
    async let indexer: Void = searchIndexers(
      book: book, kind: sourceKind, language: language, chapter: chapter, revision: revision, model: model)
    if book.kind == .manga || book.kind == .comic {
      do {
        let entries = try await model.client.aidokuSources().entries
        guard validSource(revision) else { return }
        if entries.isEmpty && book.kind == .manga { addWarning("Sources are managed in the web version") }
        await fetchFeeds(entries.map { Feed(entry: $0, offset: 0) }, book: book, language: language,
                         chapter: chapter, revision: revision, model: model)
      } catch {
        if !model.expired(error), validSource(revision) {
          addWarning("Manga sources · " + errorMessage(error))
        }
      }
    }
    _ = await indexer
  }

  private func searchIndexers(
    book: Book, kind: BookKind, language: String, chapter: String, revision: UUID, model: AppModel
  ) async {
    do {
      let response = try await model.client.search(
        query: book.title, kind: kind, language: language, catalogID: book.id,
        chapters: book.kind == .manga ? chapter : "",
        fallback: UserDefaults.standard.string(forKey: "sourceLanguageFallback"))
      guard validSource(revision) else { return }
      response.warnings.forEach(addWarning)
      let matching = response.results.filter { result in
        switch result {
        case .release(let release): release.kind == kind && release.match != nil
        case .library(let orbit): orbit.kind == kind && orbit.match != nil
        }
      }
      append(matching.map(CatalogReleaseRow.init), kind: book.kind)
    } catch {
      if !model.expired(error), validSource(revision) {
        addWarning("Indexer search · " + errorMessage(error))
      }
    }
  }

  func more(book: Book, language: String, chapter: String, model: AppModel) async {
    guard !busy, hasMore else { return }
    let revision = sourceRevision
    let feeds = moreFeeds
    moreFeeds.removeAll()
    loadingMore = true
    defer { if sourceRevision == revision { loadingMore = false } }
    await fetchFeeds(feeds, book: book, language: language, chapter: chapter, revision: revision, model: model)
  }

  private func fetchFeeds(
    _ feeds: [Feed], book: Book, language: String, chapter: String, revision: UUID, model: AppModel
  ) async {
    let client = model.client
    await withTaskGroup(of: (Feed, Result<ChaptersResponse, Error>).self) { group in
      var remaining = feeds.makeIterator()
      func add(_ feed: Feed) {
        group.addTask {
          do {
            let response = try await client.chapters(id: book.id, language: language, offset: feed.offset,
                                                     sourceID: feed.entry.id, selection: chapter)
            return (feed, .success(response))
          } catch { return (feed, .failure(error)) }
        }
      }
      for _ in 0..<3 { if let feed = remaining.next() { add(feed) } }
      for await (feed, result) in group {
        if case .failure(let error) = result, model.expired(error) { group.cancelAll(); return }
        guard validSource(revision) else { group.cancelAll(); return }
        switch result {
        case .success(let response):
          response.warnings.forEach(addWarning)
          let rows = response.rows.compactMap { row -> CatalogReleaseRow? in
            if case .chapter(let release) = row, !release.id.isEmpty { return CatalogReleaseRow(chapter: release) }
            return nil
          }
          append(rows, kind: book.kind)
          if response.more, feed.offset < 9900 {
            moreFeeds.append(.init(entry: feed.entry, offset: feed.offset + 100))
          }
        case .failure(let error):
          addWarning("Manga sources · " + (feed.offset == 0 ? feed.entry.name + " unavailable" : errorMessage(error)))
          if feed.offset > 0 { moreFeeds.append(feed) }
        }
        if let next = remaining.next() { add(next) }
      }
    }
  }

  private func append(_ incoming: [CatalogReleaseRow], kind: BookKind) {
    rows.append(contentsOf: incoming.filter { rowIDs.insert($0.id).inserted })
    if kind == .manga {
      for row in incoming { remember(row.number, special: row.isChapter ? row : nil) }
    }
    if kind == .manga || kind == .comic {
      rows.sort { (Double($0.number ?? "") ?? .infinity) < (Double($1.number ?? "") ?? .infinity) }
    }
  }

  private func addWarning(_ message: String) {
    if !warnings.contains(message) { warnings.append(message) }
  }

  private func validSource(_ revision: UUID) -> Bool { revision == sourceRevision && !Task.isCancelled }

  func browse(book: Book, language: String, model: AppModel) async {
    let revision = UUID()
    menuRevision = revision
    known.removeAll()
    hosted.removeAll()
    specials.removeAll()
    specialKeys.removeAll()
    menuWarnings.removeAll()
    menuBusy = true
    menuSlow = false
    guard !model.offline else { menuBusy = false; return }
    let limit = Task { try await Task.sleep(for: .seconds(60)); menuSlow = true }
    defer { limit.cancel(); if menuRevision == revision { menuBusy = false } }

    async let catalogue: Void = fetchChapterNumbers(book: book, revision: revision, model: model)
    do {
      let entries = try await model.client.aidokuSources().entries
      guard validMenu(revision) else { return }
      await withTaskGroup(of: Void.self) { group in
        var sources = entries.makeIterator()
        func add(_ source: AidokuEntry) {
          group.addTask {
            await self.browse(source, book: book, language: language, revision: revision, model: model)
          }
        }
        for _ in 0..<3 { if let source = sources.next() { add(source) } }
        for await _ in group {
          guard validMenu(revision) else { group.cancelAll(); return }
          if let source = sources.next() { add(source) }
        }
      }
    } catch {
      if !model.expired(error), validMenu(revision) { addMenuWarning(errorMessage(error)) }
    }
    _ = await catalogue
  }

  private func browse(
    _ source: AidokuEntry, book: Book, language: String, revision: UUID, model: AppModel
  ) async {
    do {
      for offset in stride(from: 0, to: 10_000, by: 100) {
        guard validMenu(revision) else { return }
        let menu = try await model.client.chapters(id: book.id, language: language, offset: offset,
                                                   sourceID: source.id, menu: true)
        guard validMenu(revision) else { return }
        menu.warnings.forEach(addMenuWarning)
        for row in menu.rows {
          switch row {
          case .menu(let item): remember(item.chapterNumber, special: nil)
          case .chapter(let item): remember(item.chapterNumber, special: CatalogReleaseRow(chapter: item))
          }
        }
        if !menu.more { return }
      }
    } catch {
      if !model.expired(error), validMenu(revision) { addMenuWarning(source.name) }
    }
  }

  private func fetchChapterNumbers(book: Book, revision: UUID, model: AppModel) async {
    do {
      let numbers = try await model.client.chapterList(id: book.id).numbers
      if validMenu(revision) { known.formUnion(numbers.compactMap(Self.normalize)) }
    } catch {
      if !model.expired(error), validMenu(revision) { addMenuWarning("chapter list") }
    }
  }

  private func remember(_ number: String?, special: CatalogReleaseRow?) {
    if let number = Self.normalize(number) {
      hosted.insert(number)
    } else if let special, let release = special.release, !release.id.isEmpty,
              specialKeys.insert(special.source + ":" + special.title).inserted {
      specials.append(special)
    }
  }

  private func addMenuWarning(_ warning: String) {
    if !menuWarnings.contains(warning) { menuWarnings.append(warning) }
  }

  private func validMenu(_ revision: UUID) -> Bool { revision == menuRevision && !Task.isCancelled }

  private nonisolated static func normalize(_ number: String?) -> String? {
    guard let number, number.range(of: #"^[0-9]{1,6}(\.[0-9]{1,3})?$"#, options: .regularExpression) != nil
    else { return nil }
    let parts = number.split(separator: ".")
    guard let first = parts.first, let whole = Int(first) else { return nil }
    let decimal = parts.dropFirst().first.map { String($0.reversed().drop(while: { $0 == "0" }).reversed()) } ?? ""
    return decimal.isEmpty ? String(whole) : "\(whole).\(decimal)"
  }
}
