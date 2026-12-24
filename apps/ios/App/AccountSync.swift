import AIOBooksKit
import SwiftUI

/// Bookmarks and statistics of one profile, shared with its other devices.
@MainActor @Observable final class AccountSync {
  private(set) var bookmarks = BookmarkShelf()
  /// What the other devices of this profile recorded. Kept, so statistics are complete offline.
  private(set) var others = ActivityHistory()
  /// Names of titles that are no longer in the library.
  var statTitles: [String: StatTitle] = [:]
  private let folder: URL
  private let accountID: String
  private var syncing = false
  // A server older than these features answers with 404.
  private var bookmarksMissing = false
  private var statsMissing = false

  init(folder: URL, accountID: String) {
    self.folder = folder
    self.accountID = accountID
    bookmarks = Self.read(folder.appending(path: "bookmarks.json")) ?? BookmarkShelf()
    others = Self.read(folder.appending(path: "activity-others.json")) ?? ActivityHistory()
  }

  private static func read<Value: Decodable>(_ url: URL) -> Value? {
    (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(Value.self, from: $0) }
  }

  private func write(_ value: some Encodable, _ name: String) {
    try? JSONEncoder().encode(value).write(to: folder.appending(path: name), options: .atomic)
  }

  /// One identity for each installation, as the server adds up the devices of a profile.
  static var device: String {
    let defaults = UserDefaults.standard
    if let id = defaults.string(forKey: "aio.device") { return id }
    let id = UUID().uuidString.lowercased()
    defaults.set(id, forKey: "aio.device")
    return id
  }

  func change(_ model: AppModel, _ edit: (inout BookmarkShelf) -> Void) {
    edit(&bookmarks)
    write(bookmarks, "bookmarks.json")
    Task { await sync(model) }
  }

  func run(_ model: AppModel) async {
    while !Task.isCancelled {
      await sync(model)
      do { try await Task.sleep(for: .seconds(60)) } catch { return }
    }
  }

  func sync(_ model: AppModel) async {
    guard model.active, !model.offline, !syncing else { return }
    syncing = true
    defer { syncing = false }
    do {
      if !bookmarksMissing { try await syncBookmarks(model) }
      if !statsMissing { try await syncActivity(model) }
    } catch { _ = model.expired(error) }
  }

  private func syncBookmarks(_ model: AppModel) async throws {
    do {
      // Also asks for changes from other devices when there is nothing to send.
      repeat {
        let sent = bookmarks.unsent
        let remote = try await model.client.syncBookmarks(sent, account: model.profileKey)
        guard model.active else { return }
        var next = bookmarks
        next.merge(remote, sent: sent)
        if next != bookmarks {
          bookmarks = next
          write(next, "bookmarks.json")
        }
      } while !bookmarks.unsent.isEmpty && !Task.isCancelled
    } catch ClientError.http(404, _) { bookmarksMissing = true }
  }

  private func syncActivity(_ model: AppModel) async throws {
    let key = "statsSent." + accountID
    let defaults = UserDefaults.standard
    let since = (defaults.object(forKey: key) as? NSNumber)?.int64Value ?? 0
    let latest = model.history.latest
    var parts = model.history.changes(since: since)
    if parts.isEmpty { parts = [ActivityHistory()] }
    do {
      for part in parts {
        try Task.checkCancellation()
        let reply = try await model.client.syncActivity(part, device: Self.device, account: model.profileKey)
        guard model.active else { return }
        accept(reply, model)
      }
      if latest > since { defaults.set(NSNumber(value: latest), forKey: key) }
    } catch ClientError.http(404, _) { statsMissing = true }
  }

  private func accept(_ reply: ActivityReply, _ model: AppModel) {
    if model.history.days.values.contains(where: { $0.values.contains { $0.at <= reply.cleared } }) {
      model.history.remove(through: reply.cleared)
    }
    if let titles = reply.titles, !titles.isEmpty { statTitles.merge(titles) { _, new in new } }
    for (title, moment) in reply.removed ?? [:] {
      if model.history.days.values.contains(where: { ($0[title]?.at ?? .max) <= moment }) {
        model.history.remove(title: title, through: moment)
      }
    }
    if reply.others.days != others.days {
      others = reply.others
      write(others, "activity-others.json")
    }
  }

  /// Takes one title out of the statistics on every device of this profile.
  func removeActivity(_ title: String, _ model: AppModel) async {
    do {
      let reply = try await model.client.removeActivity(item: title, device: Self.device, account: model.profileKey)
      guard model.active else { return }
      model.history.remove(title: title, through: .now)
      others.remove(title: title, through: .now)
      write(others, "activity-others.json")
      accept(reply, model)
    } catch { model.report(error) }
  }

  /// Clears statistics and history on every device of this profile.
  func clearActivity(_ model: AppModel) async throws {
    if !statsMissing {
      do {
        _ = try await model.client.syncActivity(device: Self.device, clear: true, account: model.profileKey)
      } catch ClientError.http(404, _) { statsMissing = true }
    }
    model.history = ActivityHistory()
    others = ActivityHistory()
    write(others, "activity-others.json")
  }

  /// Leaves out what the server already has from the device that made a backup.
  func withoutKnown(_ history: ActivityHistory) -> ActivityHistory {
    ActivityHistory(days: history.days.reduce(into: [:]) { days, entry in
      let rows = entry.value.filter { id, row in (others.days[entry.key]?[id]?.at ?? 0) < row.at }
      if !rows.isEmpty { days[entry.key] = rows }
    })
  }
}
