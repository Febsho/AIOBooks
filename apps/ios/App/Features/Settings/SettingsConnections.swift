import AIOBooksKit
import SwiftUI

struct ConnectionsView: View {
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @State private var config: ConnectionsOverview?
  @State private var listError: String?
  @State private var editor: SettingsConnectionDraft?
  @State private var expanded = false
  @State private var notice: String?
  @State private var revision = 0

  var body: some View {
    Form {
      Text("Changes apply to all administrators on this server.").foregroundStyle(.secondary)
      DisclosureGroup("Aidoku · Manga and comic sources", isExpanded: $expanded) {
        SettingsAidokuView()
      }
      if let listError {
        SettingsStatus(message: listError, isError: true)
        Button("Retry") { Task { await load() } }
      } else if config == nil {
        ProgressView("Loading connections …")
      }
      if let config {
        configuration(config)
        Button("New connection", systemImage: "plus") {
          editor = SettingsConnectionDraft(config: config)
        }
      }
      if let notice { SettingsStatus(message: notice) }
    }
    .settingsPage("Connections")
    .task { await load() }
    .refreshable { await load() }
    .sheet(item: $editor) { draft in
      if let config {
        SettingsConnectionEditor(draft: draft, config: config) {
          notice = "Verified and saved."
          editor = nil
          await load()
        }
      }
    }
  }

  @ViewBuilder private func configuration(_ config: ConnectionsOverview) -> some View {
    ForEach(Array(config.warnings.enumerated()), id: \.offset) { _, warning in
      SettingsStatus(message: warning, isError: true)
    }
    Section("Download servers · \(config.active.count)") {
      if config.active.isEmpty {
        Label("No download servers configured", systemImage: "server.rack").foregroundStyle(.secondary)
      }
      ForEach(Array(config.active.enumerated()), id: \.element.name) { index, server in
        let draft = SettingsConnectionDraft(server: server)
        let priority = index == 0 ? "Primary" : "Backup \(index)"
        row(draft, detail: "\(priority) · TLS \(draft.port) · \(draft.count) " + (draft.count == "1" ? "connection" : "connections"))
      }
    }
    Section("Indexer") {
      let hosts = Set(config.sources.compactMap { URLComponents(string: $0.url)?.host?.lowercased() })
      if config.builtins.isEmpty && config.sources.isEmpty {
        Text("Add an indexer to search for titles.").foregroundStyle(.secondary)
      }
      ForEach(config.builtins.filter { !hosts.contains($0.host.lowercased()) }, id: \.id) { builtin in
        row(SettingsConnectionDraft(builtin: builtin), detail: "Prowlarr")
      }
      ForEach(config.sources, id: \.id) { source in
        let draft = SettingsConnectionDraft(source: source)
        let host = URLComponents(string: source.url)?.host ?? source.url
        row(draft, detail: draft.type.settingsBadge + " · " + host, removal: .remove)
      }
    }
    Section("Cloud") {
      row(SettingsConnectionDraft(type: .torbox, existingID: "torbox", label: "TorBox"),
          detail: config.custom ? "Custom key" : "Server key", removal: config.custom ? .reset : nil)
    }
  }

  private func row(_ draft: SettingsConnectionDraft, detail: String,
                   removal: SettingsConnectionRemoval? = nil) -> some View {
    SettingsConnectionRow(draft: draft, detail: detail, removal: removal) {
      editor = draft
    } reload: {
      await load()
    }
  }

  private func load() async {
    revision += 1
    let request = revision
    listError = nil
    do {
      let result = try await model.client.connections()
      if request == revision, !Task.isCancelled { config = result }
    } catch {
      if !model.expired(error), request == revision, !Task.isCancelled { listError = errorMessage(error) }
    }
  }
}

private enum SettingsConnectionRemoval {
  case remove, reset
  var action: String { self == .reset ? "Reset" : "Remove" }
  var title: String { self == .reset ? "Reset to the server key?" : "Remove connection?" }
  func message(_ label: String) -> String {
    self == .reset ? "“\(label)” will be reset." : "“\(label)” will be removed for all administrators."
  }
}

private struct SettingsConnectionRow: View {
  let draft: SettingsConnectionDraft
  let detail: String
  let removal: SettingsConnectionRemoval?
  let edit: () -> Void
  let reload: () async -> Void
  @Environment(AppModel.self) private var model
  @State private var busy = false
  @State private var confirmation = false
  @State private var message: String?
  @State private var failed = false

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text(draft.label).font(.headline)
      Text(detail).font(.subheadline).foregroundStyle(.secondary)
      ViewThatFits(in: .horizontal) {
        HStack { actions }
        VStack(alignment: .leading) { actions }
      }
      .buttonStyle(.bordered)
      .disabled(busy)
      if let message { SettingsStatus(message: message, isError: failed) }
    }
  }

  @ViewBuilder private var actions: some View {
    Button("Test") { Task { await test() } }
      .accessibilityLabel("Test \(draft.label)")
    Button("Edit", action: edit).accessibilityLabel("Edit \(draft.label)")
    if let removal {
      Button(removal.action, role: .destructive) { confirmation = true }
        .accessibilityLabel("\(removal.action) \(draft.label)")
        .confirm(removal.title, message: removal.message(draft.label), action: removal.action, show: $confirmation) {
          Task { await remove(removal) }
        }
    }
  }

  private func test() async {
    guard !busy else { return }
    busy = true
    failed = false
    message = "Testing …"
    defer { busy = false }
    do {
      try await draft.submit(.test, client: model.client)
      message = "✓ Connected"
    } catch { report(error) }
  }

  private func remove(_ removal: SettingsConnectionRemoval) async {
    guard !busy else { return }
    busy = true
    failed = false
    message = "Please wait …"
    defer { busy = false }
    do {
      let result = try await (removal == .reset
        ? model.client.resetConnections()
        : model.client.removeConnection(id: draft.existingID ?? ""))
      guard result.ok else { throw ClientError.invalidResponse }
      message = nil
      await reload()
    } catch { report(error) }
  }

  private func report(_ error: Error) {
    if !model.expired(error), !Task.isCancelled { failed = true; message = errorMessage(error) }
  }
}

private struct SettingsConnectionDraft: Identifiable {
  let id = UUID()
  var type: ConnectionType
  var existingID: String?
  var label: String
  var preset: String?
  var address = ""
  var name = ""
  var port = "563"
  var priority = 0
  var count = "4"
  var username = ""
  var key = ""

  init(type: ConnectionType, existingID: String? = nil, label: String = "") {
    self.type = type
    self.existingID = existingID
    self.label = label
  }

  init(config: ConnectionsOverview, type: ConnectionType = .indexer) {
    self.init(type: type)
    priority = config.active.count
    let entries = type == .server ? config.servers : config.presets
    if type == .indexer || type == .server {
      preset = entries["SceneNZBs"] == nil ? entries.keys.sorted().first : "SceneNZBs"
      address = preset.flatMap { entries[$0] } ?? ""
    }
  }

  init(server: UsenetServer) {
    self.init(type: .server, existingID: server.name, label: server.host)
    address = server.host
    name = server.name
    username = server.username
    port = Self.numericText(server.port, fallback: "563")
    count = Self.numericText(server.connections, fallback: "4")
    priority = server.priority
  }

  init(source: ConnectionSource) {
    self.init(type: ConnectionType(rawValue: source.type) ?? .indexer, existingID: source.id, label: source.name)
    name = source.name
    address = source.url
  }

  init(builtin: BuiltinSource) {
    self.init(type: .indexer, existingID: "prowlarr-\(builtin.id)", label: builtin.name)
    name = builtin.name
    address = builtin.url
  }

  func submit(_ action: ConnectionAction, client: AIOBooksClient) async throws {
    let isServer = type == .server
    let result = try await client.configureConnection(
      action, type: type, id: existingID, key: key, name: preset ?? name,
      url: isServer ? nil : address, host: isServer ? address : nil,
      username: isServer ? username : nil,
      port: isServer ? Int(port) : nil, priority: isServer ? priority : nil,
      connections: isServer ? Int(count) : nil)
    guard result.ok else { throw ClientError.invalidResponse }
  }

  private static func numericText(_ value: JSONValue?, fallback: String) -> String {
    switch value {
    case let .string(text): text
    case let .integer(number): String(number)
    default: fallback
    }
  }
}

private extension ConnectionType {
  static let settingsTypes: [Self] = [.indexer, .prowlarr, .hydra, .server, .torbox]

  var settingsLabel: String {
    switch self {
    case .indexer: "Indexer · Newznab"
    case .server: "Usenet · Download server"
    default: settingsBadge
    }
  }

  var settingsBadge: String {
    switch self {
    case .indexer: "Newznab"
    case .prowlarr: "Prowlarr"
    case .hydra: "NZBHydra2"
    case .server: "Usenet"
    case .torbox: "TorBox"
    }
  }
}

private struct SettingsConnectionEditor: View {
  @State var draft: SettingsConnectionDraft
  let config: ConnectionsOverview
  let saved: () async -> Void
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @State private var working = false
  @State private var failed = false
  @State private var feedback: String?

  private var isServer: Bool { draft.type == .server }
  private var showsProvider: Bool { isServer || draft.type == .indexer }
  private var presets: [String: String] { isServer ? config.servers : config.presets }

  var body: some View {
    NavigationStack {
      Form {
        Section {
          Picker("Connection", selection: Binding(get: { draft.type }, set: reset)) {
            ForEach(ConnectionType.settingsTypes, id: \.rawValue) { Text($0.settingsLabel).tag($0) }
          }
          if showsProvider {
            Picker("Provider", selection: Binding(get: { draft.preset }, set: choose)) {
              ForEach(presets.keys.sorted(), id: \.self) { Text($0).tag(Optional($0)) }
              Text("Custom address …").tag(nil as String?)
            }
          }
          if showsName {
            LabeledContent("Name") {
              TextField("Name", text: $draft.name, prompt: Text("My indexer"))
            }
          }
          if draft.type != .torbox {
            if draft.preset != nil {
              LabeledContent(addressLabel, value: draft.address)
            } else {
              LabeledContent(addressLabel) {
                TextField(addressLabel, text: $draft.address, prompt: Text(addressExample))
                  .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
              }
            }
          }
          if isServer {
            TextField("TLS port", text: $draft.port).keyboardType(.numberPad)
            Picker("Priority", selection: $draft.priority) {
              ForEach(0...max(config.active.count, draft.priority), id: \.self) {
                Text($0 == 0 ? "Primary" : "Backup \($0)").tag($0)
              }
            }
            TextField("Connections", text: $draft.count).keyboardType(.numberPad)
            TextField("Username", text: $draft.username).textInputAutocapitalization(.never).autocorrectionDisabled()
          }
          let secretLabel = isServer ? "Password" : "API key"
          VStack(alignment: .leading, spacing: 6) {
            Text(secretLabel).accessibilityHidden(true)
            SecureField(secretLabel, text: $draft.key,
                        prompt: draft.existingID == nil ? nil : Text("Leave blank to keep the current value"))
          }
        } footer: {
          Text(help)
          if draft.type == .torbox, let url = URL(string: "https://torbox.app/settings") {
            Link("Open TorBox ↗", destination: url)
          }
        }
        Section {
          Button("Test") { Task { await submit(.test) } }.disabled(invalid)
          Button("Test & save") { Task { await submit(.save) } }.disabled(invalid)
          if let feedback { SettingsStatus(message: feedback, isError: failed) }
        }
      }
      .disabled(working)
      .settingsPage(draft.existingID == nil ? "New connection" : "Edit \(draft.label)")
      .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() }.disabled(working) } }
      .interactiveDismissDisabled(working)
      .onDisappear { draft.key = ""; draft.username = "" }
    }
  }

  private var showsName: Bool {
    draft.preset == nil && (draft.type == .indexer || draft.type == .hydra || draft.type == .prowlarr)
  }

  private var addressLabel: String {
    switch draft.type {
    case .server: "Server"
    case .prowlarr, .hydra: "Base URL"
    default: "API URL"
    }
  }

  private var addressExample: String {
    switch draft.type {
    case .server: "news.example.org"
    case .prowlarr: "https://prowlarr.example.org"
    case .hydra: "https://hydra.example.org"
    default: "https://example.org/api"
    }
  }

  private var help: String {
    switch draft.type {
    case .indexer where draft.existingID != nil:
      "Changing the URL requires a new API key. Changes apply only to AIOBooks."
    case .indexer:
      "Use the API key from your indexer account. Saved connections take priority over Prowlarr."
    case .prowlarr:
      "Find the API key under Settings → General. All enabled Usenet indexers will be searched. Allow local addresses in INDEXER_ORIGINS."
    case .hydra:
      "Enter your NZBHydra2 Newznab API key. The server adds /api automatically. Allow local addresses in INDEXER_ORIGINS."
    case .server:
      "TLS is enabled. Priority determines which server is tried first."
    case .torbox:
      "Find your API key in TorBox settings. It replaces the existing key for searches and downloads."
    }
  }

  private var invalid: Bool {
    if draft.existingID == nil && draft.key.isEmpty { return true }
    if draft.type != .torbox && draft.address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return true }
    return isServer && (!(1...65535).contains(Int(draft.port) ?? 0) || !(1...100).contains(Int(draft.count) ?? 0))
  }

  private func reset(_ type: ConnectionType) {
    draft = SettingsConnectionDraft(config: config, type: type)
    feedback = nil
  }

  private func choose(_ preset: String?) {
    reset(draft.type)
    draft.preset = preset
    draft.address = preset.flatMap { presets[$0] } ?? ""
  }

  private func submit(_ action: ConnectionAction) async {
    guard !working, !invalid else { return }
    working = true
    failed = false
    feedback = "Testing connection …"
    defer { working = false }
    do {
      try await draft.submit(action, client: model.client)
      if action == .save {
        draft.key = ""
        await saved()
      } else { feedback = "Connection successful." }
    } catch {
      if !model.expired(error), !Task.isCancelled { failed = true; feedback = errorMessage(error) }
    }
  }
}
