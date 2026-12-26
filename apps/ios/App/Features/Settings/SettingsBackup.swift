import AIOBooksKit
import SwiftUI
import UniformTypeIdentifiers

private struct SettingsBackupDocument: FileDocument {
  static let readableContentTypes: [UTType] = [.json]
  let data: Data

  init(values: [String: String]) throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    data = try encoder.encode(values)
  }

  init(configuration: ReadConfiguration) throws {
    guard let data = configuration.file.regularFileContents else { throw SettingsBackupError.invalid }
    self.data = data
  }

  func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
    FileWrapper(regularFileWithContents: data)
  }

  static func read(_ url: URL) throws -> [String: String] {
    let scoped = url.startAccessingSecurityScopedResource()
    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
    let raw = try JSONDecoder().decode([String: JSONValue].self, from: Data(contentsOf: url))
    var result: [String: String] = [:]
    for (key, value) in raw where key.hasPrefix("aio.") || key == "sourceLanguage" || key == "sourceLanguageFallback" {
      if case let .string(string) = value { result[key] = string }
      else if key == "aio.prefs", case .object = value {
        result[key] = String(decoding: try JSONEncoder().encode(value), as: UTF8.self)
      }
    }
    guard !result.isEmpty else { throw SettingsBackupError.invalid }
    return result
  }
}

private enum SettingsBackupError: LocalizedError {
  case invalid
  var errorDescription: String? { "This is not an AIOBooks backup." }
}

struct BackupView: View {
  @Environment(AppModel.self) private var model
  @Environment(Theme.self) private var theme
  @State private var document: SettingsBackupDocument?
  @State private var exporting = false
  @State private var importing = false
  @State private var pending: [String: String] = [:]
  @State private var confirmImport = false
  @State private var confirmClear = false
  @State private var busy = false
  @State private var error: String?

  var body: some View {
    Form {
      Section {
        LabeledContent {
          Button("Export") { Task { await export() } }
        } label: {
          VStack(alignment: .leading) {
            Text("Backup")
            Text("Progress, history and settings").font(.footnote).foregroundStyle(.secondary)
          }
        }
        LabeledContent("Restore") { Button("Import") { error = nil; importing = true } }
          .confirmationDialog("Import backup?", isPresented: $confirmImport, titleVisibility: .visible) {
            Button("Import", role: .destructive) { Task { await restore() } }
            Button("Cancel", role: .cancel) { pending = [:] }
          } message: {
            Text("Progress, history and settings on this device are overwritten by the file.")
          }
        LabeledContent("History and statistics") {
          Button("Clear", role: .destructive) { confirmClear = true }
        }
        .confirmationDialog("Clear history?", isPresented: $confirmClear, titleVisibility: .visible) {
          Button("Clear", role: .destructive) {
            Task {
              do { try await model.account.clearActivity(model) } catch { self.error = errorMessage(error) }
            }
          }
          Button("Cancel", role: .cancel) {}
        } message: {
          Text("Statistics and history are deleted on all your devices. Your reading positions stay.")
        }
      }
      .disabled(busy)
      if busy { ProgressView("Please wait …") }
      if let error { SettingsStatus(message: error, isError: true) }
    }
    .settingsPage("Backup")
    .fileExporter(isPresented: $exporting, document: document, contentType: .json,
                  defaultFilename: "aiobooks-backup") { result in
      if case let .failure(error) = result { self.error = errorMessage(error) }
      document = nil
    }
    .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
      guard case let .success(url) = result else {
        if case let .failure(error) = result { self.error = errorMessage(error) }
        return
      }
      Task { await prepare(url) }
    }
  }

  private static let sessionKeys: Set<String> = [
    "serverOrigin", "aio.profile", "aio.profileKey", "aio.profiles", "aio.activeProfile", "aio.signedOut",
  ]

  private var archiveKey: String { "settingsBackup." + model.accountID }

  private func prepare(_ url: URL) async {
    busy = true
    defer { busy = false }
    do {
      pending = try await Task.detached(priority: .userInitiated) { try SettingsBackupDocument.read(url) }.value
      confirmImport = true
    } catch { self.error = SettingsBackupError.invalid.localizedDescription }
  }

  private func export() async {
    guard !busy else { return }
    busy = true
    error = nil
    defer { busy = false }
    do {
      let defaults = UserDefaults.standard
      var values = (defaults.dictionary(forKey: archiveKey) as? [String: String]) ?? [:]
      for key in Self.sessionKeys { values[key] = nil }
      for (key, value) in defaults.dictionaryRepresentation() where key.hasPrefix("aio.") && !Self.sessionKeys.contains(key) {
        if (key == "aio.volume" || key.hasPrefix("aio.textSize." + model.accountID + ".")),
           let number = value as? NSNumber {
          values[key] = number.stringValue
        } else if !key.hasPrefix("aio.media."), !key.hasPrefix("aio.history."),
                  !key.hasPrefix("aio.goal."), !key.hasPrefix("aio.reader."), let string = value as? String {
          values[key] = string
        }
      }
      SettingsBackupReader.export(accountID: model.accountID, profileKey: model.profileKey, into: &values)
      let prefix = "aio.media." + model.profileKey + "."
      for (id, position) in await model.progress.snapshot.positions {
        values[prefix + id] = position.reset == true ? nil : try encode(position)
      }
      values["aio.prefs"] = try encode(theme.prefs)
      values["sourceLanguage"] = theme.language
      values["sourceLanguageFallback"] = theme.languageFallback
      values["aio.discoveryLanguage"] = theme.prefs.discoveryLanguage
      values["aio.searchLanguage"] = theme.prefs.searchLanguage
      values["aio.goal." + model.profileKey] = String(model.goal)
      values["aio.history." + model.profileKey] = try encode(model.history)
      document = try SettingsBackupDocument(values: values)
      exporting = true
    } catch { self.error = errorMessage(error) }
  }

  private func restore() async {
    guard !busy, !pending.isEmpty else { return }
    busy = true
    error = nil
    let values = pending
    pending = [:]
    defer { busy = false }
    let decoder = JSONDecoder()
    let prefix = "aio.media." + model.profileKey + "."
    let goalKey = "aio.goal." + model.profileKey
    let historyKey = "aio.history." + model.profileKey
    let defaults = UserDefaults.standard

    do {
      let positions = values.compactMap { key, string -> (String, Position)? in
        guard key.hasPrefix(prefix) else { return nil }
        let id = String(key.dropFirst(prefix.count))
        guard id.utf8.count == 32, id.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
              var record = try? decoder.decode(Position.self, from: Data(string.utf8)),
              (0..<Int.max).contains(record.file), (0...1).contains(record.done), record.at >= 0,
              record.value.map({ (0...1e12).contains($0) }) ?? true,
              record.left.map({ (0...1e12).contains($0) }) ?? true,
              record.count.map({ (0..<Int.max).contains($0) }) ?? true else { return nil }
        // A web backup may predate the current server record. Reapplying it is a new local edit.
        record.at = 0
        return (id, record)
      }
      guard model.active else { return }
      model.playback.stop()
      model.playback.reading = nil
      await model.playback.pendingSave?.value
      for (id, record) in positions {
        guard model.active else { return }
        model.tracking.cancelPending(for: id)
        let kind = model.library.first(where: { $0.id == id })?.kind ?? .ebook
        try await model.progress.save(itemID: id, kind: kind, position: record)
      }
      await model.refreshPositions()

      guard model.active else { return }
      try SettingsBackupReader.restore(values, accountID: model.accountID, profileKey: model.profileKey)
      let languages = DiscoveryLanguageMenu.options.map(\.0)
      let restoredPositionKeys = Set(positions.map { prefix + $0.0 })
      var passthrough = (defaults.dictionary(forKey: archiveKey) as? [String: String]) ?? [:]
      for key in Self.sessionKeys { passthrough[key] = nil }
      for (key, value) in values where !Self.sessionKeys.contains(key) {
        switch key {
        case "aio.prefs":
          if let prefs = Preferences.parse(value) { theme.prefs = prefs }
        case let fontKey where fontKey.hasPrefix("aio.textSize." + model.accountID + "."):
          if let points = Int(value), [14, 17, 20, 24].contains(points) { defaults.set(points, forKey: fontKey) }
        // The identity of another device would mix up both statistics.
        case "aio.discoveryLanguage", "aio.searchLanguage", "aio.device":
          break
        case "sourceLanguage":
          theme.language = SettingsTopicView.languages.contains { $0.0 == value } ? value : ""
        case "sourceLanguageFallback":
          theme.languageFallback = SettingsTopicView.languages.contains { $0.0 == value } ? value : ""
        case goalKey:
          if let goal = Int(value), [15, 30, 45, 60, 90, 120].contains(goal) { model.goal = goal }
        case historyKey:
          if let history = try? decodeHistory(value) { model.history = model.account.withoutKnown(history) }
        case "aio.volume":
          if let volume = Double(value), (0...1).contains(volume) { defaults.set(volume, forKey: key) }
        case let media where restoredPositionKeys.contains(media):
          passthrough[media] = nil
        default:
          passthrough[key] = value
          if !key.hasPrefix("aio.media."), !key.hasPrefix("aio.history."),
             !key.hasPrefix("aio.goal."), !key.hasPrefix("aio.reader.") { defaults.set(value, forKey: key) }
        }
      }
      if let language = values["aio.discoveryLanguage"], languages.contains(language) {
        theme.prefs.discoveryLanguage = language
      }
      if let language = values["aio.searchLanguage"], languages.contains(language) {
        theme.prefs.searchLanguage = language
      }
      defaults.set(passthrough, forKey: archiveKey)
    } catch {
      await model.refreshPositions()
      self.error = errorMessage(error)
    }
  }

  private func decodeHistory(_ value: String) throws -> ActivityHistory {
    let history = try JSONDecoder().decode(ActivityHistory.self, from: Data(value.utf8))
    var totalPages = 0
    var totalSeconds = 0.0
    for day in history.days.values {
      for entry in day.values {
        guard (0...100_000_000_000_000).contains(entry.at), entry.pages >= 0,
              entry.seconds >= 0, entry.seconds.isFinite,
              entry.hours?.values.allSatisfy({ $0.isFinite && $0 >= 0 && $0 <= entry.seconds + 1 }) ?? true
        else { throw SettingsBackupError.invalid }
        let (pages, overflow) = totalPages.addingReportingOverflow(entry.pages)
        totalSeconds += entry.seconds
        guard !overflow, pages < Int.max / 2, totalSeconds <= 100_000_000_000
        else { throw SettingsBackupError.invalid }
        totalPages = pages
      }
    }
    return history
  }

  private func encode<Value: Encodable>(_ value: Value) throws -> String {
    String(decoding: try JSONEncoder().encode(value), as: UTF8.self)
  }
}
