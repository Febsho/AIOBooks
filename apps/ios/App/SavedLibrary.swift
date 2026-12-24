import AIOBooksKit
import BackgroundTasks
import SwiftUI
import UserNotifications

@MainActor @Observable final class SavedLibrary {
  static let refreshID = "me.febsho.aiobooks.author-news"
  private(set) var state: SavedState?
  private(set) var news: [Book] = []
  private(set) var unavailable = false
  private(set) var updating = false
  private var checkingNews = false
  private var submitting = false

  static func normalized(_ value: String) -> String {
    value.precomposedStringWithCompatibilityMapping
      .folding(options: .caseInsensitive, locale: Locale(identifier: "en_US_POSIX"))
      .split(whereSeparator: \.isWhitespace).joined(separator: " ")
  }

  static func key(title: String, author: String) -> String {
    [title, author].map {
      normalized($0).replacingOccurrences(of: "|", with: " ").split(separator: " ").joined(separator: " ")
    }.joined(separator: "|")
  }

  static func index(_ library: [LibraryItem]) -> [String: [LibraryItem]] {
    Dictionary(grouping: library) { key(title: $0.title, author: $0.author) }
  }

  func load(_ model: AppModel) async {
    guard !model.offline, !updating else { return }
    if !unavailable { _ = await update(.get, model: model, quiet: true) }
    await flushFinished(model)
  }

  @discardableResult
  func update(_ action: SavedAction, model: AppModel, quiet: Bool = false) async -> Bool {
    guard model.active, !updating, !unavailable else { return false }
    updating = true
    defer { updating = false }
    do {
      let response = try await model.client.saved(action, account: model.username)
      try Task.checkCancellation()
      guard model.active else { return false }
      state = response
      UserDefaults.standard.set(try? JSONEncoder().encode(response), forKey: namespace + ".server")
      if case .follow = action {
        let defaults = UserDefaults.standard
        let key = "aio.authorNotificationsRequested"
        if !defaults.bool(forKey: key) {
          defaults.set(true, forKey: key)
          _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
        }
      }
      return true
    } catch ClientError.http(404, _) {
      unavailable = true
      news = []
    } catch {
      if quiet { model.expired(error) }
      else { model.report(error) }
    }
    return false
  }

  private struct FinishChange: Codable, Equatable {
    let entry: SavedState.Finished?
    let at: Int64
  }
  private var pending: [String: FinishChange] = [:]
  private var local: [String: SavedState.Finished] = [:]
  private var namespace = ""

  func restore(_ account: String) {
    namespace = "aio.completion." + account
    let defaults = UserDefaults.standard
    func read<T: Decodable>(_ key: String, as type: T.Type) -> T? {
      defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }
    state = read(namespace + ".server", as: SavedState.self)
    pending = read(namespace + ".pending", as: [String: FinishChange].self) ?? [:]
    local = read(namespace + ".local", as: [String: SavedState.Finished].self) ?? [:]
  }

  var finished: [SavedState.Finished] {
    var entries = Dictionary((state?.finished ?? []).map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
    entries.merge(local) { _, value in value }
    for (key, change) in pending { entries[key] = change.entry }
    return entries.values.sorted { $0.at > $1.at }
  }

  func finishedThisYear(_ date: Date = Date()) -> [SavedState.Finished] {
    finished.filter { Calendar.current.isDate(Date(timeIntervalSince1970: Double($0.at) / 1000),
                                             equalTo: date, toGranularity: .year) }
  }

  func isFinished(_ item: LibraryItem) -> Bool {
    finished.contains { $0.key == Self.key(title: item.title, author: item.author) }
  }

  /// Finished and not started again since: a title that is being repeated belongs to "Continue" once more.
  func isSetAside(_ item: LibraryItem, at mark: Position?) -> Bool {
    let key = Self.key(title: item.title, author: item.author)
    guard let entry = finished.first(where: { $0.key == key }) else { return false }
    guard let mark, mark.reset != true else { return true }
    return mark.done >= 0.95 || mark.at < entry.at + 60_000
  }

  func mark(_ item: LibraryItem, finished value: Bool, model: AppModel) {
    let key = Self.key(title: item.title, author: item.author)
    guard value != isFinished(item), !Self.normalized(item.title).isEmpty,
          [.audio, .ebook, .comic, .manga].contains(item.kind) else { return }
    let at = ProfileSettings.now
    let entry = value ? SavedState.Finished(key: key, title: item.title, author: item.author, kind: item.kind, at: at) : nil
    queue(key, change: FinishChange(entry: entry, at: at), model: model)
    if !value { model.finishedDownloadsToRemove.remove(item.id) }
    if value, UserDefaults.standard.bool(forKey: "aio.removeFinishedDownload." + model.accountID),
       model.local(item.id) != nil {
      model.finishedDownloadsToRemove.insert(item.id)
      model.removeFinishedDownloadsIfIdle()
    }
    model.publishWidget()
    if let position = model.positions[item.id] {
      Task { await model.tracking.sync(item, position: position, model: model) }
    }
  }

  func unfinish(_ key: String, model: AppModel) {
    if let titles = model.ownershipIndex[key] { model.finishedDownloadsToRemove.subtract(titles.map(\.id)) }
    queue(key, change: FinishChange(entry: nil, at: ProfileSettings.now), model: model)
    model.publishWidget()
  }

  private func queue(_ key: String, change: FinishChange, model: AppModel) {
    pending[key] = change
    saveCompletion()
    Task { await flushFinished(model) }
  }

  private func saveCompletion() {
    UserDefaults.standard.set(try? JSONEncoder().encode(pending), forKey: namespace + ".pending")
    UserDefaults.standard.set(try? JSONEncoder().encode(local), forKey: namespace + ".local")
  }

  func flushFinished(_ model: AppModel) async {
    guard !model.offline, !updating, !submitting else { return }
    submitting = true
    defer { submitting = false }
    while model.active, !Task.isCancelled,
          let (key, change) = pending.min(by: { $0.value.at < $1.value.at }) {
      if unavailable { local[key] = change.entry }
      else {
        let action = change.entry.map(SavedAction.finish) ?? .unfinish(key)
        if !(await update(action, model: model, quiet: true)) && !unavailable { return }
        if unavailable { local[key] = change.entry }
      }
      if pending[key] == change { pending[key] = nil }
      saveCompletion()
    }
  }

  func authorNews(_ model: AppModel) async {
    guard model.active, !model.offline, !checkingNews, !unavailable,
      let authors = state?.authors, !authors.isEmpty else { return }
    let defaults = UserDefaults.standard
    let key = "aio.authorNews." + model.accountID
    let now = Date()
    guard now.timeIntervalSince1970 - defaults.double(forKey: key) >= 86_400 else {
      if news.isEmpty, let data = defaults.data(forKey: key + ".books") {
        news = (try? JSONDecoder().decode([Book].self, from: data)) ?? []
      }
      return
    }
    checkingNews = true
    defer { checkingNews = false }
    defaults.set(now.timeIntervalSince1970, forKey: key)
    do {
      let books = try await model.client.savedNews(account: model.username)
      try Task.checkCancellation()
      guard model.active else { return }
      news = books
      defaults.set(try? JSONEncoder().encode(books), forKey: key + ".books")
      let center = UNUserNotificationCenter.current()
      let authorization = await center.notificationSettings().authorizationStatus
      guard Preferences.load().notifyAuthors,
        authorization == .authorized || authorization == .provisional else { return }
      var notified = Set(defaults.stringArray(forKey: key + ".notified") ?? [])
      for book in followedNews {
        guard model.active, !Task.isCancelled else { return }
        let titleKey = Self.key(title: book.shortTitle, author: book.author)
        guard !notified.contains(titleKey) else { continue }
        let content = UNMutableNotificationContent()
        content.title = "New from your authors"
        content.body = "\(book.shortTitle) by \(book.author)"
        content.sound = .default
        let request = UNNotificationRequest(identifier: key + "." + titleKey, content: content, trigger: nil)
        if (try? await center.add(request)) != nil {
          notified.insert(titleKey)
          defaults.set(Array(notified), forKey: key + ".notified")
        }
      }
    } catch { model.expired(error) }
  }

  var followedNews: [Book] {
    let names = Set(state?.authors.map { Self.normalized($0.name) } ?? [])
    return news.filter { book in
      ([book.author] + book.authorNames).contains { names.contains(Self.normalized($0)) }
    }
  }

  func follows(_ name: String) -> Bool {
    let key = Self.normalized(name)
    return state?.authors.contains { Self.normalized($0.name) == key } == true
  }

  static func scheduleRefresh() async {
    guard !(await BGTaskScheduler.shared.pendingTaskRequests()).contains(where: { $0.identifier == refreshID })
    else { return }
    let request = BGAppRefreshTaskRequest(identifier: refreshID)
    request.earliestBeginDate = Date().addingTimeInterval(86_400)
    try? BGTaskScheduler.shared.submit(request)
  }
}

extension AppModel {
  func ownedBook(_ book: Book) -> LibraryItem? {
    guard !book.title.isEmpty else { return nil }
    let key = SavedLibrary.key(title: book.title, author: book.author)
    let short = SavedLibrary.key(title: book.shortTitle, author: book.author)
    let matches = ownershipIndex[key] ?? []
    let shortMatches = short == key ? [] : ownershipIndex[short] ?? []
    return matches.first { $0.kind == book.kind } ?? shortMatches.first { $0.kind == book.kind }
      ?? matches.first ?? shortMatches.first
  }
}
