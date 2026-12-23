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
    guard !model.offline, !updating, !unavailable else { return }
    _ = await update(.get, model: model, quiet: true)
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
      state = nil
      news = []
    } catch {
      if quiet { model.expired(error) }
      else { model.report(error) }
    }
    return false
  }

  func record(_ item: LibraryItem, position: Position, model: AppModel) -> Bool {
    guard position.done >= SavedState.finishedThreshold, position.reset != true, !unavailable else { return false }
    let key = Self.key(title: item.title, author: item.author)
    let namespace = "aio.finished." + model.accountID
    let defaults = UserDefaults.standard
    guard !Self.normalized(item.title).isEmpty,
      [.audio, .ebook, .comic, .manga].contains(item.kind),
      !(defaults.stringArray(forKey: namespace) ?? []).contains(key),
      state?.finished.contains(where: { $0.key == key }) != true
    else { return false }

    var pending = pendingFinished(model)
    guard pending[key] == nil else { return false }
    let at = position.at > 0 ? position.at : Int64(Date().timeIntervalSince1970 * 1000)
    pending[key] = .init(key: key, title: item.title, author: item.author, kind: item.kind, at: at)
    savePending(pending, model)
    return true
  }

  private func pendingFinished(_ model: AppModel) -> [String: SavedState.Finished] {
    guard let data = UserDefaults.standard.data(forKey: "aio.pendingFinished." + model.accountID) else { return [:] }
    return (try? JSONDecoder().decode([String: SavedState.Finished].self, from: data)) ?? [:]
  }

  private func savePending(_ entries: [String: SavedState.Finished], _ model: AppModel) {
    UserDefaults.standard.set(try? JSONEncoder().encode(entries), forKey: "aio.pendingFinished." + model.accountID)
  }

  func flushFinished(_ model: AppModel) async {
    guard !model.offline, !unavailable, !updating, !submitting else { return }
    submitting = true
    defer { submitting = false }
    let namespace = "aio.finished." + model.accountID
    let defaults = UserDefaults.standard
    for entry in pendingFinished(model).values.sorted(by: { $0.at < $1.at }) {
      if Task.isCancelled || !model.active { return }
      if state?.finished.contains(where: { $0.key == entry.key }) != true {
        guard await update(.finish(entry), model: model, quiet: true) else { return }
      }
      defaults.set((defaults.stringArray(forKey: namespace) ?? []) + [entry.key], forKey: namespace)
      var remaining = pendingFinished(model)
      remaining[entry.key] = nil
      savePending(remaining, model)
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
