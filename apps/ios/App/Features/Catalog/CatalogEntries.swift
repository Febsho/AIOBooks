import AIOBooksKit
import SwiftUI

enum CatalogLoad<Value> {
  case loading, value(Value), failed(String)
}

@MainActor private final class CatalogRequests<Key: Hashable, Value: Sendable> {
  private struct Entry {
    let token: UUID
    let response: Task<Value, Error>
    var expires: Date
  }

  private let capacity: Int
  private var entries: [Key: Entry] = [:]
  private var order: [Key] = []

  init(capacity: Int) { self.capacity = capacity }

  func load(
    _ key: Key, lifetime: (Value) -> TimeInterval,
    request: @escaping @Sendable () async throws -> Value
  ) async throws -> Value {
    if let current = entries[key], current.expires > Date() {
      return try await current.response.value
    }
    remove(key)
    if order.count >= capacity, let oldest = order.first { remove(oldest) }
    let token = UUID()
    let response = Task { try await request() }
    entries[key] = Entry(token: token, response: response, expires: .distantFuture)
    order.append(key)
    do {
      let value = try await response.value
      if entries[key]?.token == token {
        let seconds = lifetime(value)
        if seconds > 0 { entries[key]?.expires = Date().addingTimeInterval(seconds) }
        else { remove(key) }
      }
      return value
    } catch {
      if entries[key]?.token == token { remove(key) }
      throw error
    }
  }

  private func remove(_ key: Key) {
    entries.removeValue(forKey: key)
    order.removeAll { $0 == key }
  }

  func cancel() {
    entries.values.forEach { $0.response.cancel() }
    entries.removeAll()
    order.removeAll()
  }
}

@MainActor @Observable final class CatalogController {
  private struct ShelfKey: Hashable {
    let kind: BookKind
    let day: Int
  }

  private struct SearchKey: Hashable {
    let kind: BookKind
    let query: String
  }

  @ObservationIgnored private let shelves = CatalogRequests<ShelfKey, [CatalogGroup]>(capacity: 8)
  @ObservationIgnored private let searches = CatalogRequests<SearchKey, [Book]>(capacity: 120)
  @ObservationIgnored private let details = CatalogRequests<String, Book?>(capacity: 100)
  @ObservationIgnored private var ratingQueue: [String] = []
  @ObservationIgnored private var ratingBatch: Set<String> = []
  @ObservationIgnored private var ratingWorker: Task<Void, Never>?
  @ObservationIgnored private var jobRevision = 0
  @ObservationIgnored private var resolvingImports = false
  @ObservationIgnored private var lastImportCheck = Date.distantPast

  private(set) var ratings: [String: Rating?] = [:]
  private var playWhenReady: Set<String> = []
  private(set) var playingCatalogIDs: Set<String> = []
  var opening = ""
  private(set) var jobs: [Job] = []
  private(set) var jobsLoaded = false
  private(set) var jobError: String?
  private(set) var jobActions: Set<String> = []
  // An empty value represents a submission awaiting its server-assigned job ID.
  private(set) var transfers: [String: String] = [:]
  /// The release that was not started because its title is in the library already.
  var conflict: String?

  func run(_ model: AppModel) async {
    defer {
      searches.cancel()
      details.cancel()
      ratingWorker?.cancel()
    }
    async let prefetch: Void = prefetchShelves(model)
    while !Task.isCancelled {
      await refreshJobs(model)
      do { try await Task.sleep(for: .seconds(2)) } catch { break }
    }
    shelves.cancel()
    await model.covers.cancelPending()
    _ = await prefetch
  }

  private func prefetchShelves(_ model: AppModel) async {
    do { try await Task.sleep(for: .milliseconds(1200)) } catch { return }
    let loads = CatalogKinds.all.map { kind in
      Task {
        do { _ = try await groups(kind, client: model.client) }
        catch { if !Task.isCancelled { model.expired(error) } }
      }
    }
    await withTaskCancellationHandler {
      for load in loads { await load.value }
    } onCancel: {
      for load in loads { load.cancel() }
    }
  }

  func groups(_ kind: BookKind, client: AIOBooksClient) async throws -> [CatalogGroup] {
    try await shelves.load(.init(kind: kind, day: catalogUTCDay), lifetime: { groups in
      guard groups.contains(where: { !$0.items.isEmpty }),
            groups.first?.title.hasPrefix("Offline") != true else { return 0 }
      let appleCount = groups.count { $0.title.contains("Apple Books") }
      return appleCount == groups.count || (kind != .manga && appleCount < 5) ? 30 : 1800
    }) {
      try await client.catalog(kind: kind).groups
    }
  }

  func search(_ query: String, kind: BookKind, client: AIOBooksClient) async throws -> [Book] {
    try await searches.load(.init(kind: kind, query: query.lowercased()), lifetime: { _ in 300 }) {
      try await client.catalog(kind: kind, query: query).groups.first?.items ?? []
    }
  }

  func detail(_ book: Book, client: AIOBooksClient) async throws -> Book? {
    guard Self.enriches(book) else { return nil }
    return try await details.load(book.id, lifetime: { $0 == nil ? 0 : 900 }) {
      try await client.detail(id: book.id).book
    }
  }

  static func enriches(_ book: Book) -> Bool {
    !book.id.hasPrefix("apple-") && (book.kind == .ebook || book.kind == .comic
      || book.kind == .audio && book.description.isEmpty && book.id.hasPrefix("apple:"))
  }

  func rating(_ book: Book) -> Rating? { book.rating ?? ratings[book.id] ?? nil }

  func queueRating(_ book: Book, priority: Bool = false, model: AppModel) {
    guard book.rating == nil, ratings[book.id] == nil, !book.id.isEmpty,
          book.kind != .manga, !book.id.hasPrefix("apple-"),
          !ratingBatch.contains(book.id) else { return }
    if priority {
      ratingQueue.removeAll { $0 == book.id }
      ratingQueue.insert(book.id, at: 0)
    } else if !ratingQueue.contains(book.id) {
      ratingQueue.append(book.id)
    }
    guard ratingWorker == nil else { return }
    ratingWorker = Task { [weak model] in
      defer { ratingWorker = nil }
      try? await Task.sleep(for: .milliseconds(90))
      while !ratingQueue.isEmpty, !Task.isCancelled, let model {
        let ids = Array(ratingQueue.prefix(8))
        ratingQueue.removeFirst(ids.count)
        ratingBatch = Set(ids)
        do {
          let response = try await model.client.ratings(ids: ids)
          try Task.checkCancellation()
          for id in ids { ratings[id] = .some(response.ratings[id] ?? nil) }
        } catch {
          if model.expired(error) { break }
        }
        ratingBatch.removeAll()
      }
    }
  }

  func play(_ book: Book, language: String, model: AppModel) async -> Bool {
    guard playingCatalogIDs.insert(book.id).inserted else { return false }
    defer { playingCatalogIDs.remove(book.id) }
    do {
      let result = try await model.client.play(catalogID: book.id, kind: book.kind, language: language,
                                               fallback: UserDefaults.standard.string(forKey: "sourceLanguageFallback") ?? "",
                                               repick: true)
      if let id = result.itemId, !id.isEmpty {
        await model.refreshLibrary()
        if let item = model.libraryByID[id] { model.openStarted(item) }
        else {
          await model.refreshLibrary()
          if let item = model.libraryByID[id] { model.openStarted(item) }
          else { model.toast = model.libraryError ?? "Title not found in My Library." }
        }
      } else if let id = result.jobId, !id.isEmpty {
        playWhenReady.insert(id)
        opening = "Preparing stream…"
        await refreshJobs(model)
      } else {
        if model.router.streamPick == nil {
          model.toast = result.message ?? "Choose a release from the list."
        }
        return true
      }
    } catch {
      if !model.expired(error) { model.toast = errorMessage(error) }
    }
    return false
  }

  func refreshJobs(_ model: AppModel) async {
    jobRevision += 1
    let revision = jobRevision
    guard !model.needsSignIn else { return }
    do {
      let response = try await model.client.jobs()
      guard revision == jobRevision, !Task.isCancelled else { return }
      let previous = Dictionary(jobs.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
      let completed = response.jobs.contains { job in
        let now = !job.active && (job.committed == true || job.status == "Import complete")
        let old = previous[job.id]
        return now && (old == nil || old?.active == true || old?.committed != true && old?.status != "Import complete")
      }
      if jobs != response.jobs { jobs = response.jobs }
      for job in response.jobs where playWhenReady.contains(job.id) && (job.committed == true || !job.active) {
        playWhenReady.remove(job.id)
        if job.committed == true {
          opening = ""
          Task { await model.openLibrary(itemID: job.itemId, folder: job.title) }
        } else if !job.detail.isEmpty {
          opening = job.detail
        }
      }
      let resolving = !model.offline && resolveOfflineImports(model)
      if completed && jobsLoaded && !resolving { Task { await model.refreshLibrary() } }
      let ids = Set(response.jobs.map(\.id))
      let current = transfers.filter { $0.value.isEmpty || ids.contains($0.value) }
      if current != transfers { transfers = current }
      jobsLoaded = true
      jobError = nil
    } catch {
      if !model.expired(error), revision == jobRevision, !Task.isCancelled {
        jobError = errorMessage(error)
      }
    }
  }

  private func resolveOfflineImports(_ model: AppModel) -> Bool {
    guard !resolvingImports, -lastImportCheck.timeIntervalSinceNow > 8 else { return false }
    let key = "aio.offlineImportJobs." + model.accountID
    let defaults = UserDefaults.standard
    let pending = Set(defaults.stringArray(forKey: key) ?? [])
    let terminal = jobs.filter { pending.contains($0.id) && !$0.active }
    guard !terminal.isEmpty else { return false }
    resolvingImports = true
    lastImportCheck = Date()
    Task {
      defer { resolvingImports = false }
      if terminal.contains(where: { $0.committed == true || $0.status == "Import complete" }) {
        await model.refreshLibrary()
      }
      guard model.active, !model.offline else { return }
      var resolved = Set<String>()
      for job in terminal {
        if job.committed == true || job.status == "Import complete" {
          let item = if let id = job.itemId { model.libraryByID[id] }
            else { model.library.first { $0.folder == job.title } }
          guard let item else { continue }
          if model.downloads.titles[item.id] == nil && model.transfers[item.id] == nil {
            model.importOffline(item)
          }
        }
        resolved.insert(job.id)
      }
      let current = Set(defaults.stringArray(forKey: key) ?? [])
      defaults.set(Array(current.subtracting(resolved)), forKey: key)
    }
    return true
  }

  func job(for release: Release) -> Job? {
    guard let id = transfers[release.id], !id.isEmpty else { return nil }
    return jobs.first { $0.id == id }
  }

  func transferBusy(_ release: Release) -> Bool {
    guard transfers[release.id] != nil else { return false }
    return job(for: release)?.active ?? true
  }

  func submit(
    _ release: Release, selection: ReleaseSelection, reviewID: String,
    fallback: Bool, model: AppModel
  ) {
    guard !transferBusy(release) else { return }
    transfers[release.id] = ""
    if let catalogID = selection.catalogID {
      LastCatalogSource.save(LastCatalogSource.fingerprint(release), account: model.accountID, catalogID: catalogID)
    }
    Task {
      do {
        let response = try await model.client.startDownload(
          selection, reviewID: reviewID, allowFallback: fallback, stream: true)
        guard response.ok else { throw ClientError.invalidResponse }
        if !response.itemId.isEmpty {
          transfers.removeValue(forKey: release.id)
          await model.refreshLibrary()
          if let item = model.libraryByID[response.itemId] { model.openStarted(item) }
          else {
            await model.refreshLibrary()
            if let item = model.libraryByID[response.itemId] { model.openStarted(item) }
            else { model.toast = model.libraryError ?? "Title not found in My Library." }
          }
          return
        }
        guard !response.jobId.isEmpty else { throw ClientError.invalidResponse }
        transfers[release.id] = response.jobId
        playWhenReady.insert(response.jobId)
        opening = "Preparing stream…"
        await refreshJobs(model)
      } catch ClientError.exists(let message) {
        transfers.removeValue(forKey: release.id)
        conflict = release.id
        try? await Task.sleep(for: .seconds(1))
        if conflict == release.id {
          conflict = nil
          model.report(ClientError.exists(message))
        }
      } catch {
        transfers.removeValue(forKey: release.id)
        model.report(error)
      }
    }
  }

  func act(_ action: JobAction, on job: Job, model: AppModel) async {
    guard jobActions.insert(job.id).inserted else { return }
    defer { jobActions.remove(job.id) }
    do {
      _ = try await model.client.job(id: job.id, action: action)
      await refreshJobs(model)
      if action == .delete { await model.refreshLibrary() }
    } catch {
      model.report(error)
      await refreshJobs(model)
    }
  }
}

var catalogUTCDay: Int { Int(floor(Date().timeIntervalSince1970 / 86_400)) }

enum CatalogKinds {
  static let all: [BookKind] = [.audio, .ebook, .comic, .manga]

  static func singular(_ kind: BookKind) -> String {
    switch kind {
    case .audio: "Audiobook"
    case .ebook: "Book"
    case .comic: "Comic"
    case .manga: "Manga"
    default: kind.rawValue.capitalized
    }
  }

  static func plural(_ kind: BookKind) -> String {
    kind == .manga ? "Manga" : singular(kind) + "s"
  }
}

enum CatalogLanguages {
  static let options: [(code: String, name: String)] = [
    ("", "All languages"), ("de", "German"), ("en", "English"), ("fr", "French"),
    ("es", "Spanish"), ("it", "Italian"), ("pt", "Portuguese"), ("nl", "Dutch"),
    ("pl", "Polish"), ("ru", "Russian"), ("uk", "Ukrainian"), ("ja", "Japanese"),
    ("ko", "Korean"), ("zh", "Chinese"), ("ar", "Arabic"), ("hi", "Hindi"),
    ("sv", "Swedish"), ("da", "Danish"), ("no", "Norwegian"), ("fi", "Finnish"),
    ("tr", "Turkish"),
  ]

  static func name(_ code: String?) -> String? {
    guard let code, !code.isEmpty else { return nil }
    return options.first { $0.code == code }?.name
  }
}

struct CatalogLanguagePicker: View {
  let title: String
  @Environment(Theme.self) private var theme

  var body: some View {
    @Bindable var theme = theme
    Picker(title, selection: $theme.language) {
      ForEach(CatalogLanguages.options, id: \.code) { option in
        Text(option.name).tag(option.code)
      }
    }
  }
}

func catalogText(_ value: JSONValue?) -> String? {
  switch value {
  case .string(let text): text.isEmpty ? nil : text
  case .integer(let number): String(number)
  case .number(let number): String(number)
  case .bool(let value): value ? "true" : "false"
  default: nil
  }
}

func catalogUnique(_ books: [Book]) -> [Book] {
  var order: [String] = []
  var byID: [String: Book] = [:]
  for book in books {
    if byID.updateValue(book, forKey: book.id) == nil { order.append(book.id) }
  }
  return order.compactMap { byID[$0] }
}

func catalogURL(_ value: String?) -> URL? {
  guard let value, let url = URL(string: value),
        ["https", "http"].contains(url.scheme?.lowercased() ?? ""), url.host != nil else { return nil }
  return url
}

/// The library servers sit next to the AIOBooks server (aiobooks.host, bookorbit.host, bookshelf.host),
/// so their addresses follow from the one the user signed in to.
func siblingURL(_ name: String, path: String = "") -> URL? {
  let origin = UserDefaults.standard.string(forKey: "serverOrigin") ?? ""
  guard let host = URL(string: origin)?.host, host.hasPrefix("aiobooks.") else { return nil }
  return catalogURL("https://" + name + host.dropFirst("aiobooks".count) + path)
}

func catalogCount(_ value: Int) -> String {
  value.formatted(.number.locale(Locale(identifier: "en_US")))
}
