import AIOBooksKit
import SwiftUI

struct LibraryPaper: Codable, Equatable {
  var layout = "Single", size = "Fit page", tone = "Original", font = 17
  var turn: String?
  var rtl = false, edges = true, preload = true
  var panelMode: Bool?
  var translate: Bool?
  var language: String?
  var automaticLayout: Bool?
  var translating: Bool { translate == true }
  var targetLanguage: String {
    let target = language ?? Locale.current.language.languageCode?.identifier ?? "de"
    return PageTranslation.languages.contains(target) ? target : "de"
  }
  var guided: Bool { panelMode == true }
  var paired: Bool { !guided && layout != "Single" }
  func start(_ n: Int) -> Int {
    if !paired { return n }
    return layout == "Double" ? n - n % 2 : max(0, n - (n + 1) % 2)
  }
  func width(_ n: Int) -> Int { paired && (n != 0 || layout == "Double") ? 2 : 1 }
  @MainActor static func saved(for kind: BookKind, account: String, itemID: String? = nil) -> Self {
    let key = "aio.media." + account + "." + kind.rawValue
    let defaults = UserDefaults.standard
    var paper = defaults.data(forKey: key).flatMap {
      try? JSONDecoder().decode(Self.self, from: $0)
    } ?? Self(rtl: kind == .manga, automaticLayout: true)
    if kind == .ebook, let itemID {
      paper.font = defaults.object(forKey: fontKey(account: account, itemID: itemID)) as? Int
        ?? Preferences.load().readerFont
    }
    return paper
  }

  static func migrateTextSize(account: String, library: [LibraryItem], positions: [String: Position]) {
    let defaults = UserDefaults.standard
    let migrated = "readerFontMigrated." + account
    guard !defaults.bool(forKey: migrated) else { return }
    defer { defaults.set(true, forKey: migrated) }
    guard let data = defaults.data(forKey: "aio.media." + account + ".ebook"),
          let previous = try? JSONDecoder().decode(Self.self, from: data),
          [14, 20, 24].contains(previous.font) else { return }
    for item in library where item.kind == .ebook && positions[item.id].map({ $0.reset != true }) == true {
      let key = fontKey(account: account, itemID: item.id)
      if defaults.object(forKey: key) == nil { defaults.set(previous.font, forKey: key) }
    }
  }

  static func fontKey(account: String, itemID: String) -> String {
    "aio.textSize." + account + "." + itemID
  }

  func options(bounds: CGSize, scale: Double, textLayout: Bool) -> ReaderOptions {
    let w = bounds.width / (paired ? 2 : 1)
    let h = bounds.height
    let column = max(280, min(w, max(340, h * 0.7))).rounded()
    let limit = AdaptiveLayout(size: bounds).isWide ? AdaptiveLayout.pageWidth : 900
    let textWidth = min(limit, column)
    let shown =
      textLayout
      ? textWidth
      : size == "Fit page" ? min(w, h * 0.8) : w * (size == "Enlarge" ? 1.65 : 1)
    return ReaderOptions(
      width: Int(min(2800, max(800, shown * min(3, scale))).rounded()),
      layout: textLayout
        ? "\(Int(textWidth))x\(Int(max(400,min(1400,h)).rounded()))x\(font)" : nil)
  }
  var color: Color {
    switch tone {
    case "Warm": Color(red: 0.98, green: 0.93, blue: 0.82)
    case "Night": Color(white: 0.09)
    default: .white
    }
  }
}
struct LibraryLeaf: Identifiable, Sendable {
  let id: Int
  let image: UIImage?
  let text: String
  @concurrent static func decode(_ source: ReaderPage, _ n: Int, limit: Int) async throws -> Self {
    if source.image.isEmpty { return Self(id: n, image: nil, text: source.text) }
    guard let data = source.inlineImage,
      let sourceImage = CGImageSourceCreateWithData(data as CFData, nil),
      let thumbnail = CGImageSourceCreateThumbnailAtIndex(
        sourceImage, 0,
        [
          kCGImageSourceCreateThumbnailFromImageAlways: true,
          kCGImageSourceThumbnailMaxPixelSize: limit,
          kCGImageSourceShouldCacheImmediately: true,
          kCGImageSourceCreateThumbnailWithTransform: true,
        ] as CFDictionary)
    else {
      throw ClientError.invalidResponse
    }
    return Self(id: n, image: UIImage(cgImage: thumbnail), text: source.text)
  }
}
@MainActor @Observable final class LibraryPages {
  let book: LibraryItem
  var paper = LibraryPaper()
  var file = 0
  var page = 0
  var count = 0
  var visible: [LibraryLeaf] = []
  private var translations: [String: LibraryLeaf] = [:]
  var translationNote: String?
  private func translationKey(_ page: Int, _ language: String) -> String { "\(file)/\(page)/\(language)" }
  /// The page as it should be drawn: translated once that is ready.
  func shown(_ leaves: [LibraryLeaf]) -> [LibraryLeaf] {
    guard paper.translating else { return leaves }
    return leaves.map { translations[translationKey($0.id, paper.targetLanguage)] ?? $0 }
  }
  var untranslated: [LibraryLeaf] {
    visible.filter { translations[translationKey($0.id, paper.targetLanguage)] == nil }
  }
  func store(_ leaf: LibraryLeaf, of original: LibraryLeaf, into language: String) {
    guard paper.translating, paper.targetLanguage == language,
          visible.contains(where: { $0.id == original.id }) else { return }
    if translations.count >= 24 { translations.removeAll() }
    translations[translationKey(leaf.id, language)] = leaf
  }
  func translationStarted() { translationNote = "Translating …" }
  func translationEnded(_ error: String?) { translationNote = error }
  var status = "Loading …"
  var failed = false
  var loading = true
  var zoom = 1.0
  var offset = CGSize.zero
  var clock = ActivityClock()
  var download: URL?
  var downloading = false
  var message: String?
  private weak var model: AppModel?
  private var bounds = CGSize.zero
  private var viewport = AdaptiveLayout()
  private var scale = 1.0
  private var generation = UUID()
  private var work: Task<Void, Never>?
  private var preload: Task<Void, Never>?
  private var sharper: Task<Void, Never>?
  private var preparation: Task<Void, Never>?
  private var fetching: Task<Void, Never>?
  private var raw: [Int: ReaderPage] = [:]
  private var decoded: [Int: LibraryLeaf] = [:]
  private var bytes = 0
  private var opened = false
  private var prefsKey = ""
  private var lastFile = -1
  private var importedPaper: LibraryPaper?
  private var coverage = ReadingCoverage()
  var nextTitle: LibraryItem?
  var nextCatalogBook: Book?
  var reachedEndByTurning = false
  init(_ book: LibraryItem) { self.book = book }
  var ext: String {
    book.files.indices.contains(file)
      ? book.files[file].ext.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
      : ""
  }
  var textLayout: Bool { ["epub", "mobi", "fb2"].contains(ext) }
  var panels: [ComicPanel] = []
  var panelIndex = 0
  var canZoom: Bool { !paper.guided && paper.size == "Fit page" && visible.first?.image != nil }
  // The format preference stays the same when the window changes size.
  var displayPaper: LibraryPaper {
    guard paper.automaticLayout == true, !paper.guided, paper.size == "Fit page",
          viewport.isWide, viewport.isLandscape, viewport.size.height >= 440 else { return paper }
    var display = paper
    display.layout = book.kind == .ebook ? "Double" : "Cover + pairs"
    return display
  }
  var next: Int { page + displayPaper.width(page) }
  var previous: Int { displayPaper.start(max(0, page - 1)) }
  var mark: Position {
    ReaderProgress.position(
      file: file, files: book.files.count, page: page, count: count, viewed: visible.count)
  }
  func label(_ n: Int) -> String {
    guard count > 0 else { return "—" }
    let last = min(count, n + displayPaper.width(n))
    return "\(n+1)" + (last > n + 1 ? "–\(last)" : "") + " / \(count)"
  }
  var options: ReaderOptions {
    model?.local(book.id)?.options ?? displayPaper.options(bounds: bounds, scale: scale, textLayout: textLayout)
  }

  private var readerKey: String { "reader." + book.kind.rawValue }
  private var titleKey: String { "title." + book.id }
  func applyPreferences() {
    guard let model else { return }
    let shared: ReaderPreferences? = model.settings.values.get(readerKey)
    let title: TitlePreferences? = model.settings.values.get(titleKey)
    if let shared {
      if shared.layout != paper.layout { paper.automaticLayout = false }
      paper.layout = ["Single", "Double", "Cover + pairs"].contains(shared.layout) ? shared.layout : "Single"
      paper.size = ["Fit page", "Fit width", "Enlarge"].contains(shared.size) ? shared.size : "Fit page"
      paper.tone = ["Original", "Warm", "Night"].contains(shared.tone) ? shared.tone : "Original"
      paper.turn = ["flip", "fade", "none"].contains(shared.turn) ? shared.turn : "flip"
      paper.rtl = shared.rtl
      paper.edges = shared.edges
      paper.preload = shared.preload
      if PageTranslation.languages.contains(shared.translateTo) { paper.language = shared.translateTo }
    }
    if let font = title?.font, [14, 17, 20, 24].contains(font) { paper.font = font }
    importedPaper = paper
  }

  var preferencesChanged: [String: PreferenceEntry] {
    guard let model else { return [:] }
    return model.settings.values.entries.filter { $0.key == readerKey || $0.key == titleKey }
  }

  private var sharedPaper: ReaderPreferences {
    ReaderPreferences(layout: paper.layout, size: paper.size, tone: paper.tone,
      turn: paper.turn ?? Preferences.load().turn, rtl: paper.rtl, edges: paper.edges,
      preload: paper.preload, translateTo: paper.targetLanguage)
  }
  func open(_ model: AppModel, size: CGSize, viewport: AdaptiveLayout, scale: Double, bookmark: Bookmark? = nil) async {
    self.model = model
    bounds = size
    self.viewport = viewport
    self.scale = scale
    prefsKey = "aio.media." + model.accountID + "." + book.kind.rawValue
    paper = .saved(for: book.kind, account: model.accountID, itemID: book.id)
    applyPreferences()
    coverage = model.loadCoverage(ReadingCoverage.self, book) ?? ReadingCoverage()
    model.playback.reading = nil
    model.history.record(book)
    model.category = book.kind
    await model.playback.pull(book, limit: 2500)
    guard !Task.isCancelled else { return }
    opened = true
    let position = model.positions[book.id]
    file = position.map { ReaderProgress.resumeFile($0, files: book.files.count) } ?? 0
    if let bookmark { open(bookmark) }
    else { load(0, resume: position, save: position == nil || position?.reset == true) }
  }
  func resize(_ size: CGSize, viewport: AdaptiveLayout) {
    bounds = size
    self.viewport = viewport
    if opened { relayout() }
  }
  func setLayout(_ value: String) {
    paper.layout = value
    paper.automaticLayout = false
  }
  func setFont(_ value: Int) {
    guard let model else { return }
    UserDefaults.standard.set(value, forKey: LibraryPaper.fontKey(account: model.accountID, itemID: book.id))
    paper.font = value
    model.editTitle(book.id) { $0.font = value }
  }

  func update(_ old: LibraryPaper) {
    guard opened else { return }
    UserDefaults.standard.set(try? JSONEncoder().encode(paper), forKey: prefsKey)
    let fromSync = importedPaper == paper
    importedPaper = nil
    if let model, !fromSync, [BookKind.ebook, .comic, .manga].contains(book.kind),
       old.layout != paper.layout || old.automaticLayout != paper.automaticLayout
       || old.size != paper.size || old.tone != paper.tone
       || old.turn != paper.turn || old.rtl != paper.rtl || old.edges != paper.edges
       || old.preload != paper.preload || old.targetLanguage != paper.targetLanguage {
      model.settings.set(sharedPaper, for: readerKey, model: model)
    }
    if old.rtl != paper.rtl { recognized.removeAll() }
    if old.guided != paper.guided || (paper.guided && old.rtl != paper.rtl)
      || old.layout != paper.layout || old.automaticLayout != paper.automaticLayout
      || old.font != paper.font || old.size != paper.size {
      relayout()
    } else if old.preload != paper.preload {
      warm()
    }
  }
  func reloadVariant() {
    guard opened else { return }
    relayout()
  }
  private func relayout() {
    let position = visible.isEmpty ? model?.positions[book.id] : mark
    clear()
    load(0, resume: position, save: false, delay: true)
  }
  func select(_ index: Int, page target: Int = 0, turned: Bool = false) {
    guard book.files.indices.contains(index) else { return }
    if index == file { load(target, turned: turned); return }
    file = index
    clear()
    visible = []
    page = 0
    count = 0
    clearDownload()
    load(target, turned: turned)
  }
  private func clearDownload() {
    fetching?.cancel()
    if let download { try? FileManager.default.removeItem(at: download.deletingLastPathComponent()) }
    download = nil
    downloading = false
  }
  private func clear() {
    generation = UUID()
    preparation?.cancel()
    work?.cancel()
    preload?.cancel()
    sharper?.cancel()
    archiveTask?.cancel()
    archiveTask = nil
    indexing = false
    indexError = false
    contents = ReaderContents()
    chapterLevels = [:]
    indexedContents = false
    scanned = 0
    recognized.removeAll()
    translations.removeAll()
    translationNote = nil
    raw.removeAll()
    decoded.removeAll()
    bytes = 0
    zoom = 1
    offset = .zero
  }
  func close(visibleToUser: Bool) {
    opened = false
    clear()
    clearDownload()
    guard let model else { return }
    if !visible.isEmpty, model.active {
      clock.tick(reading: book, readerVisible: visibleToUser, into: &model.history)
      model.playback.reading = book
      model.playback.readPage = page
    }
    visible = []
    Task {
      await model.playback.flush()
      await model.account.sync(model)
    }
  }
  private func fetch(_ n: Int) async throws -> ReaderPage {
    try Task.checkCancellation()
    if let found = raw[n] { return found }
    guard let model, book.files.indices.contains(file) else { throw ClientError.invalidResponse }
    let data: ReaderPage
    if let local = model.local(book.id) {
      data = try await local.page(file: file, page: n)
    } else {
      data = try await model.client.readerPage(itemID: book.id, file: file, page: n, options: options)
    }
    try Task.checkCancellation()
    guard data.count > 0, data.count <= 100000, n < data.count else {
      throw ClientError.invalidResponse
    }
    if let found = raw[n] { return found }
    recordHeading(data.text, page: n)
    let cost = data.image.utf8.count + data.text.utf8.count + 128
    if bytes + cost <= 90_000_000 {
      raw[n] = data
      bytes += cost
    }
    return data
  }
  var contents = ReaderContents()
  var chapterLevels: [Int: Int] = [:]
  private(set) var indexedContents = false
  var scanned = 0
  var indexing = false
  var indexError = false
  private var archiveTask: Task<Void, Never>?
  private var recognized = [Int: String]()

  var showFiles: Bool {
    book.files.count > 1 || book.files.first.flatMap { ReaderContents.fileChapter($0.name) } != nil
  }

  var hasContents: Bool {
    showFiles || !contents.starts.isEmpty || indexing || indexError
      || (ext != "cbz" && !indexedContents && scanned < count)
  }

  func chapter(at n: Int) -> Int? {
    let end = n + displayPaper.width(n)
    return contents.starts.keys.filter { $0 < end }.max()
  }

  func fileTitle(_ i: Int) -> String {
    let name = (book.files[i].name as NSString).deletingPathExtension
    return name.isEmpty ? "File \(i+1)" : name
  }

  private func indexArchive() {
    guard archiveTask == nil, !indexedContents, let model, book.files.indices.contains(file) else { return }
    if let chapters = model.local(book.id)?.chapters(file: file) {
      applyChapters(chapters)
      return
    }
    guard !model.offline else { return }
    let path = book.files[file].url
    indexing = true
    let token = generation
    // The list may still arrive later, but nobody should watch a spinner for minutes.
    Task { [weak self] in
      try? await Task.sleep(for: .seconds(30))
      if let self, self.generation == token { self.indexing = false }
    }
    archiveTask = Task {
      defer { if !Task.isCancelled { indexing = false } }
      do {
        do {
          let chapters = try await model.client.readerContents(itemID: book.id, file: file, layout: options.layout)
          try Task.checkCancellation()
          applyChapters(chapters)
        } catch ClientError.http(404, _) {
          guard ["cbz", "epub"].contains(ext) else { return }
          let found = try await ReaderContents.archive(client: model.client, path: path, comic: ext == "cbz", count: count)
          try Task.checkCancellation()
          contents = found
          for (n, data) in raw { recordHeading(data.text, page: n) }
        }
      } catch {
        if !Task.isCancelled { indexError = true }
      }
    }
  }

  private func applyChapters(_ chapters: [ReaderChapter]) {
    indexedContents = true
    for chapter in chapters where (0..<count).contains(chapter.page) {
      contents.starts[chapter.page] = chapter.title
      chapterLevels[chapter.page] = max(0, min(5, chapter.level - 1))
    }
  }

  private func recordHeading(_ text: String, page n: Int) {
    guard !indexedContents, ext != "cbz", let title = contents.heading(text),
      contents.starts[n-1] != title else { return }
    contents.starts[n] = title
  }

  func scanHeadings() async {
    guard !indexedContents else { return }
    guard !loading, let model else { return }
    let token = generation
    await archiveTask?.value
    guard !Task.isCancelled, !indexedContents, token == generation, ext != "cbz" else { return }
    let local = model.local(book.id)
    var request = options
    request.inline = false
    indexError = false
    do {
      while scanned < count {
        try Task.checkCancellation()
        let n = scanned
        let data: ReaderPage
        if let cached = raw[n] { data = cached }
        else if let local { data = try await local.page(file: file, page: n) }
        else {
          data = try await model.client.readerPage(itemID: book.id, file: file, page: n, options: request)
        }
        try Task.checkCancellation()
        guard token == generation else { return }
        guard data.count == count else { throw ClientError.invalidResponse }
        recordHeading(data.text, page: n)
        scanned += 1
        await Task.yield()
      }
    } catch { if !Task.isCancelled { indexError = true } }
  }

  func exportPage(_ n: Int) async throws -> CGImage {
    guard let original = visible.first(where: { $0.id == n }) else { throw ClientError.invalidResponse }
    let translated = paper.translating ? translations[translationKey(n, paper.targetLanguage)] : nil
    var leaf = translated ?? original
    if translated == nil, let model, !model.offline, model.local(book.id) == nil, leaf.image != nil {
      var request = options
      request.width = 3200
      if let data = try? await model.client.readerPage(itemID: book.id, file: file, page: n, options: request),
         let highRes = try? await LibraryLeaf.decode(data, n, limit: 4200) {
        leaf = highRes
      }
    }
    let image = leaf.image ?? PageTranslation.plainBookPage(leaf.text, size: CGSize(width: 720, height: 980), font: 30)
    guard let image, let toned = PageTranslation.applyTone(paper.tone, to: image) else {
      throw ClientError.invalidResponse
    }
    return toned
  }

  func onlineTranslation(_ leaf: LibraryLeaf, target: String) async throws -> LibraryLeaf? {
    guard let model, !model.offline, book.kind == .ebook else { return nil }
    let file = self.file
    let options = self.options
    while !Task.isCancelled {
      do {
        switch try await model.client.translatedPage(itemID: book.id, file: file, page: leaf.id,
                                                     language: target, options: options) {
        case .preparing(let progress):
          translationNote = "Preparing language · " + min(1, max(0, progress)).formatted(.percent.precision(.fractionLength(0)))
          try await Task.sleep(for: .seconds(2))
        case .ready(let page, _, let translated):
          if !translated { return leaf }
          return try await LibraryLeaf.decode(page, leaf.id, limit: 3200)
        }
      } catch ClientError.http(let code, _) where [404, 501, 503].contains(code) { return nil }
      catch let error as URLError where error.isConnectivityFailure { return nil }
      catch ClientError.unauthorized { model.expired(ClientError.unauthorized(nil)); return nil }
    }
    throw CancellationError()
  }

  func search(_ query: String) async throws -> (hits: [BookSearch.Hit], more: Bool) {
    guard let model else { throw CancellationError() }
    let token = generation
    if !model.offline {
      do {
        let response = try await model.client.searchBook(itemID: book.id, file: file, query: query, layout: options.layout)
        guard token == generation else { throw CancellationError() }
        return (response.hits, response.more)
      } catch ClientError.http(404, _) {}
      catch let error as URLError where error.isConnectivityFailure {}
    }
    let local = model.local(book.id)
    guard local != nil || !model.offline else { return ([], false) }
    var request = options
    request.inline = false
    var results: [BookSearch.Hit] = []
    let file = self.file
    for page in 0..<count {
      try Task.checkCancellation()
      guard token == generation else { throw CancellationError() }
      let text = if let local { try await local.page(file: file, page: page).text }
      else { try await model.client.readerPage(itemID: book.id, file: file, page: page, options: request).text }
      results += BookSearch.matches(query, in: text, page: page, limit: 51 - results.count)
      if results.count > 50 { return (Array(results.prefix(50)), true) }
    }
    return (results, false)
  }

  func loadNextCatalogBook() async {
    guard reachedEndByTurning, nextTitle == nil, let model else { return }
    let next = await model.nextCatalogInSeries(after: book)
    if !Task.isCancelled { nextCatalogBook = next }
  }

  func thumbnail(_ n: Int) async -> LibraryLeaf? {
    guard let model, n >= 0, n < count else { return nil }
    let file = self.file
    let data: ReaderPage?
    if let raw = raw[n] { data = raw }
    else if let local = model.local(book.id) { data = try? await local.page(file: file, page: n) }
    else {
      var request = options
      request.width = 600
      data = try? await model.client.readerPage(itemID: book.id, file: file, page: n, options: request)
    }
    guard let data, self.file == file, !Task.isCancelled else { return nil }
    return try? await LibraryLeaf.decode(data, n, limit: 180)
  }

  var recapKey: RecapKey {
    RecapKey(account: model?.accountID ?? "", book: book.id, file: file, page: page,
      count: count, rtl: paper.rtl, layout: options.layout, width: options.width, download: model?.local(book.id)?.identity)
  }

  func recapChunks(at key: RecapKey, progress: (String) -> Void) async throws -> [String] {
    guard let model, key == recapKey, !loading else { throw CancellationError() }
    let local = model.local(book.id)
    var request = options
    request.inline = false
    var texts: [String] = []
    var bytes = 0
    let pages = RecapSource.pages(through: key.page)
    for (index, n) in pages.enumerated() {
      try Task.checkCancellation()
      guard key == recapKey, !loading else { throw CancellationError() }
      let text: String
      if book.kind == .comic || book.kind == .manga {
        progress("Reading page \(index+1) of \(pages.count)…")
        if let cached = recognized[n] { text = cached }
        else {
          let data = try await fetch(n)
          guard data.count == key.count else { throw ClientError.invalidResponse }
          if let image = try await LibraryLeaf.decode(data, n, limit: 2400).image {
            text = try await ComicText.read(image, rtl: key.rtl)
          } else { text = data.text }
          try Task.checkCancellation()
          guard key == recapKey, !loading else { throw CancellationError() }
          if recognized.count >= 96 { recognized.removeAll() }
          recognized[n] = text
        }
      } else if let cached = raw[n] {
        text = cached.text
      } else if let leaf = decoded[n] {
        text = leaf.text
      } else {
        let source: ReaderPage
        if let local {
          source = try await local.page(file: key.file, page: n)
        } else {
          source = try await model.client.readerPage(itemID: key.book, file: key.file,
            page: n, options: request)
        }
        guard source.count == key.count else { throw ClientError.invalidResponse }
        text = source.text
      }
      if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        texts.append(text)
        bytes += text.utf8.count
        if bytes >= RecapSource.byteLimit { break }
      }
    }
    return RecapSource.chunks(newestFirst: texts)
  }

  private func leaf(_ n: Int) async throws -> LibraryLeaf {
    try Task.checkCancellation()
    if let found = decoded[n] { return found }
    let data = try await fetch(n)
    let image = try await LibraryLeaf.decode(data, n, limit: displayPaper.paired ? 2048 : 2800)
    try Task.checkCancellation()
    decoded[n] = image
    return image
  }
  func cached(_ n: Int) -> [LibraryLeaf] {
    guard n >= 0, n < count else { return [] }
    let range = n..<min(count, n + displayPaper.width(n))
    let result = range.compactMap { decoded[$0] }
    return result.count == range.count ? result : []
  }
  func prepareTurn(_ n: Int, completion: @escaping @MainActor (Bool) -> Void) {
    preparation?.cancel()
    preload?.cancel()
    preparation = Task {
      guard !Task.isCancelled, n >= 0, n < count else { return }
      let indicator = Task {
        try? await Task.sleep(for: .milliseconds(180))
        if !Task.isCancelled { status = "Loading page …" }
      }
      defer {
        indicator.cancel()
        if !Task.isCancelled && !loading { status = "" }
      }
      do {
        for i in n..<min(count, n + displayPaper.width(n)) { _ = try await leaf(i) }
        try Task.checkCancellation()
        completion(true)
      } catch {
        if !Task.isCancelled, model?.expired(error) != true { completion(false) }
      }
    }
  }
  func cancelPreparation() {
    preparation?.cancel()
    if !loading && !failed { status = "" }
  }
  func follow(_ position: Position?) {
    guard let position, opened else { return }
    let newFile = ReaderProgress.resumeFile(position, files: book.files.count)
    if newFile == file, !loading, !visible.isEmpty {
      let destination = displayPaper.start(
        ReaderProgress.resumePage(position, file: file, files: book.files.count, count: count))
      if destination == page { return }
    }
    clear()
    visible = []
    count = 0
    page = 0
    if file != newFile { clearDownload() }
    file = newFile
    load(0, resume: position, save: false)
  }
  func open(_ bookmark: Bookmark) {
    guard opened, book.files.indices.contains(bookmark.file) else { return }
    if bookmark.file != file {
      file = bookmark.file
      clear()
      visible = []
      page = 0
      count = 0
      clearDownload()
    }
    load(0, bookmark: bookmark)
  }
  func load(
    _ target: Int, resume: Position? = nil, bookmark: Bookmark? = nil, save: Bool = true, delay: Bool = false,
    fade: Bool = false, backward: Bool = false, turned: Bool = false
  ) {
    guard let model, opened, model.active else { return }
    preparation?.cancel()
    work?.cancel()
    preload?.cancel()
    sharper?.cancel()
    generation = UUID()
    let token = generation
    failed = false
    loading = true
    status = visible.isEmpty ? "Loading …" : ""
    let shown = visible
    // A page that is already decoded replaces the old one in the same frame. Otherwise the old
    // page would flash back after the turn animation until the task below has run.
    let ready = displayPaper.start(max(0, target))
    let leaves = cached(ready)
    if !paper.guided, resume == nil, bookmark == nil, !delay, !fade, !leaves.isEmpty {
      zoom = 1
      offset = .zero
      visible = leaves
      page = ready
    }
    work = Task {
      let indicator = Task {
        try? await Task.sleep(for: .milliseconds(180))
        if !Task.isCancelled, token == generation { status = "Loading page …" }
      }
      defer { indicator.cancel() }
      var n = target
      do {
        if delay { try await Task.sleep(for: .milliseconds(300)) }
        let total = try await fetch(0).count
        guard total > 0 else { throw ClientError.invalidResponse }
        if let resume {
          n = ReaderProgress.resumePage(resume, file: file, files: book.files.count, count: total)
        }
        if let bookmark { n = bookmark.page(of: total) }
        n = displayPaper.start(min(total - 1, max(0, n)))
        var result = [try await leaf(n)]
        if displayPaper.width(n) > 1, n + 1 < total { result.append(try await leaf(n + 1)) }
        var detected: [ComicPanel] = []
        if paper.guided, let image = result.first?.image {
          detected = await PanelPage.detect(image, rtl: paper.rtl)
        }
        guard token == generation, !Task.isCancelled else { return }
        panels = detected
        panelIndex = backward ? max(0, detected.count - 1) : 0
        let views =
          lastFile == file
          ? result.filter { v in !shown.contains { $0.id == v.id } }.count : result.count
        if shown.isEmpty { clock = ActivityClock() }
        lastFile = file
        count = total
        indexArchive()
        zoom = 1
        offset = .zero
        withAnimation(fade ? .easeOut(duration: 0.26) : nil) {
          visible = result
          page = n
        }
        loading = false
        status = ""
        clock.viewedPages(views, of: book, into: &model.history)
        let finished = coverage.see(file: file, count: total, pages: result.map(\.id),
                                    files: book.files.count, turned: turned)
        model.saveCoverage(coverage, book)
        if finished { model.saved.mark(book, finished: true, model: model) }
        if turned, file == book.files.count - 1, result.last?.id == total - 1 {
          if !finished { resolveCoverageCounts(model, finalFile: file, count: total, visible: result.map(\.id)) }
          reachedEndByTurning = true
          nextTitle = model.nextInSeries(after: book)
        }
        warm()
        if save {
          let position = mark
          await model.playback.write(book, position)
        }
      } catch {
        guard token == generation, !Task.isCancelled, !model.expired(error) else { return }
        if n > 0, visible.isEmpty {
          load(0, save: false)
          return
        }
        failed = true
        loading = false
        status = "Page unavailable. "
      }
    }
  }
  private func resolveCoverageCounts(_ model: AppModel, finalFile: Int, count: Int, visible: [Int]) {
    let missing = coverage.uncountedFiles(in: book.files.count)
    guard !missing.isEmpty else { return }
    let options = self.options
    Task { [weak self, book, coverage] in
      var atTurn = coverage
      var learned: [Int: Int] = [:]
      for index in missing {
        guard model.active else { return }
        let page: ReaderPage?
        if let local = model.local(book.id) { page = try? await local.page(file: index, page: 0) }
        else {
          var request = options
          request.inline = false
          request.width = 600
          page = try? await model.client.readerPage(itemID: book.id, file: index, page: 0, options: request)
        }
        if let page {
          atTurn.learn(file: index, pages: page.count)
          learned[index] = page.count
        }
      }
      guard model.active else { return }
      var latest = model.loadCoverage(ReadingCoverage.self, book) ?? atTurn
      for (file, total) in learned where latest.uncountedFiles(in: book.files.count).contains(file) {
        latest.learn(file: file, pages: total)
      }
      self?.coverage = latest
      model.saveCoverage(latest, book)
      if atTurn.see(file: finalFile, count: count, pages: visible, files: book.files.count, turned: true) {
        model.saved.mark(book, finished: true, model: model)
      }
    }
  }

  private func warm() {
    preload?.cancel()
    let low = max(0, page - 2)
    let high = min(count, page + visible.count + 2)
    decoded = decoded.filter { $0.key >= low && $0.key < high }
    guard paper.preload, high > low else { return }
    let total = count
    preload = Task {
      do {
        for n in (low..<high).sorted(by: { abs($0 - page - 1) < abs($1 - page - 1) }) {
          try Task.checkCancellation()
          _ = try await leaf(n)
        }
        for n in high..<total {
          try Task.checkCancellation()
          if bytes > 89_000_000 { return }
          _ = try await fetch(n)
          if raw[n] == nil { return }
        }
        for n in (0..<low).reversed() {
          try Task.checkCancellation()
          if bytes > 89_000_000 { return }
          _ = try await fetch(n)
          if raw[n] == nil { return }
        }
      } catch { model?.expired(error) }
    }
  }
  func sharpen() {
    sharper?.cancel()
    guard let model, model.local(book.id) == nil, zoom > 1, ext != "cbz" else { return }
    sharper = Task {
      do {
        try await Task.sleep(for: .milliseconds(250))
        var request = options
        request.width = min(3200, Int(Double(request.width ?? 800) * zoom))
        for (i, v) in visible.enumerated() {
          let page = try await model.client.readerPage(
            itemID: book.id, file: file, page: v.id, options: request)
          let leaf = try await LibraryLeaf.decode(page, v.id, limit: 3200)
          try Task.checkCancellation()
          guard visible.indices.contains(i), visible[i].id == v.id else { return }
          visible[i] = leaf
        }
      } catch { model.expired(error) }
    }
  }
  func downloadFile() {
    guard let model, book.files.indices.contains(file) else { return }
    let part = book.files[file]
    downloading = true
    fetching = Task {
      defer { if !Task.isCancelled { downloading = false } }
      do {
        let dir = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { if download == nil || Task.isCancelled { try? FileManager.default.removeItem(at: dir) } }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let name = (part.name as NSString).lastPathComponent
        let url = dir.appending(path: name.isEmpty || name == "." || name == ".." ? "Book" : name)
        _ = try await model.client.downloadResource(part.url, to: url)
        try Task.checkCancellation()
        download = url
      } catch { if !Task.isCancelled, !model.expired(error) { message = errorMessage(error) } }
    }
  }
}
