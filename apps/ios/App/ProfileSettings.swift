import AIOBooksKit
import SwiftUI

@MainActor @Observable final class ProfileSettings {
  private(set) var values = ProfilePreferences()
  private let file: URL
  private var running = false
  private var unsupported = false
  @ObservationIgnored private var debounce: Task<Void, Never>?

  init(folder: URL) {
    file = folder.appending(path: "preferences.json")
    if let data = try? Data(contentsOf: file),
       let decoded = try? JSONDecoder().decode(ProfilePreferences.self, from: data) {
      values = decoded
    }
  }

  static var now: Int64 { Int64(Date().timeIntervalSince1970 * 1000) }

  func set(_ value: (some Encodable)?, for key: String, model: AppModel) {
    var next = values
    guard next.set(value, for: key, at: Self.now) else { return }
    persist(next)
    debounce?.cancel()
    debounce = Task { [weak self, weak model] in
      do { try await Task.sleep(for: .seconds(1)) } catch { return }
      if let model { await self?.sync(model) }
    }
  }

  private func persist(_ snapshot: ProfilePreferences) {
    values = snapshot
    try? JSONEncoder().encode(snapshot).write(to: file, options: .atomic)
  }

  func run(_ model: AppModel) async {
    while !Task.isCancelled {
      await sync(model)
      do { try await Task.sleep(for: .seconds(60)) } catch { return }
    }
  }

  func sync(_ model: AppModel) async {
    guard model.active, !model.offline, !running, !unsupported else { return }
    running = true
    defer { running = false }
    do {
      while !Task.isCancelled {
        let sent = values.batch()
        let delta = try await model.client.preferences(since: values.revision, changes: sent, account: model.profileKey)
        guard model.active, !Task.isCancelled else { return }
        var next = values
        next.merge(delta, sent: sent)
        if next != values { persist(next) }
        if next.pending.isEmpty || next.batch().isEmpty { return }
      }
    } catch ClientError.http(404, _) {
      unsupported = true
    } catch { model.expired(error) }
  }
}

extension AppModel {
  var goal: Int {
    get {
      let value: GoalPreferences? = settings.values.get("goal")
      return value?.minutes ?? UserDefaults.standard.object(forKey: "aio.goal." + accountID) as? Int ?? 30
    }
    set { settings.set(GoalPreferences(minutes: newValue), for: "goal", model: self) }
  }

  func editTitle(_ id: String, _ change: (inout TitlePreferences) -> Void) {
    let key = "title." + id
    var value: TitlePreferences = settings.values.get(key) ?? TitlePreferences()
    change(&value)
    settings.set(value, for: key, model: self)
  }

  func saveCollection(_ collection: BookCollection) {
    settings.set(collection, for: collection.key, model: self)
  }

  func deleteCollection(_ collection: BookCollection) {
    settings.set(nil as BookCollection?, for: collection.key, model: self)
  }

  func loadCoverage<T: Decodable>(_ type: T.Type, _ item: LibraryItem) -> T? {
    guard let data = UserDefaults.standard.data(forKey: "aio.coverage.\(accountID).\(item.id)") else { return nil }
    return try? JSONDecoder().decode(type, from: data)
  }

  func saveCoverage(_ coverage: some Encodable, _ item: LibraryItem) {
    UserDefaults.standard.set(try? JSONEncoder().encode(coverage), forKey: "aio.coverage.\(accountID).\(item.id)")
  }
}
