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
    for (key, value) in raw where key.hasPrefix("aio.") || key == "sourceLanguage" {
      if case let .string(string) = value { result[key] = string }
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
          Button("Clear", role: .destructive) { model.history = ActivityHistory() }
          Button("Cancel", role: .cancel) {}
        } message: {
          Text("Statistics and history on this device are deleted. Your reading positions stay.")
        }
      }
      .disabled(busy)
      if busy { ProgressView("Please wait …") }
      if let error { SettingsStatus(message: error, isError: true) }
    }
    .settingsPage("Data on this device")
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
      for (key, value) in defaults.dictionaryRepresentation() where key.hasPrefix("aio.") {
        if key == "aio.volume", let number = value as? NSNumber {
          values[key] = number.stringValue
        } else if !key.hasPrefix("aio.media."), !key.hasPrefix("aio.history."),
                  !key.hasPrefix("aio.goal."), !key.hasPrefix("aio.reader."), let string = value as? String {
          values[key] = string
        }
      }
      SettingsBackupReader.export(accountID: model.accountID, username: model.username, into: &values)
      let prefix = "aio.media." + model.username + "."
      for (id, position) in await model.progress.snapshot.positions {
        values[prefix + id] = position.reset == true ? nil : try encode(position)
      }
      values["aio.prefs"] = try encode(theme.prefs)
      values["sourceLanguage"] = theme.language
      values["aio.goal." + model.username] = String(model.goal)
      values["aio.history." + model.username] = try encode(model.history)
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
    let prefix = "aio.media." + model.username + "."
    let goalKey = "aio.goal." + model.username
    let historyKey = "aio.history." + model.username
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
      try SettingsBackupReader.restore(values, accountID: model.accountID, username: model.username)
      let restoredPositionKeys = Set(positions.map { prefix + $0.0 })
      var passthrough = (defaults.dictionary(forKey: archiveKey) as? [String: String]) ?? [:]
      for (key, value) in values {
        switch key {
        case "aio.prefs":
          theme.prefs = preferences(value)
        case "sourceLanguage":
          theme.language = SettingsView.languages.contains { $0.0 == value } ? value : ""
        case goalKey:
          if let goal = Int(value), [15, 30, 45, 60, 90, 120].contains(goal) { model.goal = goal }
        case historyKey:
          if let history = try? decodeHistory(value) { model.history = history }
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

  private func preferences(_ value: String) -> Preferences {
    guard let fields = try? JSONDecoder().decode([String: JSONValue].self, from: Data(value.utf8)) else {
      return Preferences.load()
    }
    func option(_ key: String, allowed: [String], fallback: String) -> String {
      guard case let .string(value) = fields[key], allowed.contains(value) else { return fallback }
      return value
    }
    var result = Preferences()
    if case let .string(accent) = fields["accent"],
       accent.range(of: "^#[0-9a-fA-F]{6}$", options: .regularExpression) != nil {
      result.accent = accent.lowercased()
    }
    result.theme = option("theme", allowed: Array(Theme.backgrounds.keys), fallback: result.theme)
    result.motion = option("motion", allowed: ["full", "reduced"], fallback: result.motion)
    result.start = option("start", allowed: AppTab.allCases.filter { $0 != .search }.map(\.rawValue), fallback: result.start)
    result.skip = option("skip", allowed: ["10", "15", "30", "45"], fallback: result.skip)
    result.speed = option("speed", allowed: ["0.8", "1", "1.15", "1.25", "1.5", "1.75", "2"], fallback: result.speed)
    result.rewind = option("rewind", allowed: ["0", "5", "10", "30"], fallback: result.rewind)
    result.turn = option("turn", allowed: ["flip", "fade", "none"], fallback: result.turn)
    return result
  }

  private func encode<Value: Encodable>(_ value: Value) throws -> String {
    String(decoding: try JSONEncoder().encode(value), as: UTF8.self)
  }
}
