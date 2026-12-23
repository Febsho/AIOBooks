import AIOBooksKit
import SwiftUI

struct SettingsAidokuView: View {
  @Environment(AppModel.self) private var model
  @State private var state: AidokuState?
  @State private var address = ""
  @State private var filter = ""
  @State private var sources: [String: String]?
  @State private var selected = ""
  @State private var series = ""
  @State private var busy = false
  @State private var message: String?
  @State private var failed = false

  var body: some View {
    Text("Paste an HTTPS source-list URL that you choose. Only sources you connect are searched. Extensions can make network requests and may require sign-in.")
      .font(.subheadline).foregroundStyle(.secondary)
      .task { if state == nil { await load() } }
    Group {
      if let state {
        ForEach(state.entries, id: \.id) { entry in
          SettingsAidokuRow(entry: entry, busy: busy) { action, username, password in
            await perform(action, entry: entry, username: username, password: password)
          }
        }
      } else if failed {
        Button("Retry") { Task { await load() } }
      }
      VStack(alignment: .leading, spacing: 6) {
        Text("Your source list URL (HTTPS)").accessibilityHidden(true)
        TextField("Your source list URL (HTTPS)", text: Binding(get: { address }, set: changeAddress),
                  prompt: Text("https://your-host.example/sources/index.json"))
          .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
      }
      Button("Load list") { Task { await loadIndex(address) } }
        .disabled(!validHTTPS(address))
      LabeledContent("Find a source") {
        TextField("Find a source", text: $filter, prompt: Text("Name, language or ID"))
          .onChange(of: filter) { selected = ""; updateCount() }
      }
      Picker("Source", selection: $selected) {
        Text("Choose a source").tag("")
        ForEach(filtered, id: \.self) { adapter in Text(sources?[adapter] ?? adapter).tag(adapter) }
      }
      if selected == "multi.cubari" {
        VStack(alignment: .leading, spacing: 6) {
          Text("Series JSON with direct image links").accessibilityHidden(true)
          TextField("Series JSON with direct image links", text: $series, prompt: Text("https://…/series.json"))
            .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
        }
      }
      Button("Connect") { Task { await connect() } }
        .disabled(selected.isEmpty || !validHTTPS(address) || (selected == "multi.cubari" && !validHTTPS(series)))
    }
    .disabled(busy)
    if busy { ProgressView("Please wait …") }
    if let message, !busy { SettingsStatus(message: message, isError: failed) }
  }

  private var filtered: [String] {
    guard let sources else { return [] }
    let query = filter.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    return sources.keys.filter { key in
      query.isEmpty || (key + " " + (sources[key] ?? "")).lowercased().contains(query)
    }.sorted { (sources[$0] ?? $0).localizedStandardCompare(sources[$1] ?? $1) == .orderedAscending }
  }

  private func changeAddress(_ value: String) {
    address = value
    sources = nil
    selected = ""
    failed = false
    message = nil
  }

  private func updateCount() {
    guard sources != nil else { return }
    failed = false
    message = "\(filtered.count) sources found · Choose one to connect."
  }

  private func validHTTPS(_ value: String) -> Bool {
    guard let url = URLComponents(string: value.trimmingCharacters(in: .whitespacesAndNewlines)),
          url.scheme?.lowercased() == "https", let host = url.host, !host.isEmpty else { return false }
    return true
  }

  private func load() async {
    guard !busy else { return }
    busy = true
    failed = false
    message = nil
    do {
      let result = try await model.client.aidokuSources()
      state = result
      if address.isEmpty { address = result.index }
      busy = false
      if !result.index.isEmpty, address == result.index, sources == nil { await loadIndex(result.index) }
    } catch { busy = false; report(error) }
  }

  private func loadIndex(_ address: String) async {
    guard !busy else { return }
    busy = true
    failed = false
    message = nil
    defer { busy = false }
    do {
      sources = try await model.client.aidokuIndex(address.trimmingCharacters(in: .whitespacesAndNewlines)).sources
      selected = ""
      updateCount()
    } catch { report(error) }
  }

  private func connect() async {
    guard !busy, !selected.isEmpty else { return }
    busy = true
    failed = false
    message = nil
    defer { busy = false }
    do {
      state = try await model.client.connectAidoku(
        adapter: selected, index: address.trimmingCharacters(in: .whitespacesAndNewlines),
        series: selected == "multi.cubari" ? series.trimmingCharacters(in: .whitespacesAndNewlines) : nil)
      message = "Source connected."
    } catch { report(error) }
  }

  private func perform(_ action: AidokuAction, entry: AidokuEntry,
                       username: String?, password: String?) async {
    guard !busy else { return }
    busy = true
    failed = false
    message = nil
    defer { busy = false }
    do {
      state = try await model.client.aidoku(action, id: entry.id, username: username, password: password)
      message = switch action {
      case .login: "Signed in."
      case .logout: "Signed out."
      case .reset: "Source cache cleared."
      case .update: "Source list checked and package reloaded."
      case .remove: nil
      }
    } catch { report(error) }
  }

  private func report(_ error: Error) {
    if !model.expired(error), !Task.isCancelled { failed = true; message = errorMessage(error) }
  }
}

private struct SettingsAidokuRow: View {
  let entry: AidokuEntry
  let busy: Bool
  let perform: (AidokuAction, String?, String?) async -> Void
  @State private var username = ""
  @State private var password = ""
  @State private var disconnect = false

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text(entry.name).font(.headline)
      if entry.adapter == "en.madokami" {
        let host = URLComponents(string: entry.index)?.host ?? "your configured source list"
        SettingsStatus(message: "This login is shared. Only sign in if you trust the extension from \(host).")
        TextField("Madokami username", text: $username).textContentType(.username)
          .textInputAutocapitalization(.never).autocorrectionDisabled()
        SecureField("Madokami password", text: $password).textContentType(.password)
        Button("Sign in") {
          let secret = password
          password = ""
          Task { await perform(.login, username.trimmingCharacters(in: .whitespacesAndNewlines), secret) }
        }.disabled(username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || password.isEmpty)
      }
      ViewThatFits(in: .horizontal) {
        HStack { actions }
        VStack(alignment: .leading) { actions }
      }
    }
    .buttonStyle(.bordered)
    .disabled(busy)
    .confirm("Disconnect source?", message: "“\(entry.name)” is no longer searched.",
             action: "Disconnect", show: $disconnect) {
      Task { await perform(.remove, nil, nil) }
    }
    .onDisappear { password = "" }
  }

  @ViewBuilder private var actions: some View {
    if !["multi.mangadex", "multi.cubari"].contains(entry.adapter) { button("Update", action: .update) }
    if entry.adapter == "en.comix" { button("Reset cache", action: .reset) }
    if entry.adapter == "en.madokami" { button("Sign out", action: .logout) }
    Button("Disconnect", role: .destructive) { disconnect = true }
      .accessibilityLabel("Disconnect \(entry.name)")
  }

  private func button(_ title: String, action: AidokuAction) -> some View {
    Button(title) { Task { await perform(action, nil, nil) } }
      .accessibilityLabel("\(title) \(entry.name)")
  }
}
