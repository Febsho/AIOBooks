import AIOBooksKit
import SwiftUI

struct SyncView: View {
  @Environment(AppModel.self) private var model
  @State private var overview: SyncOverview?
  @State private var busy = false
  @State private var error: String?

  var body: some View {
    Form {
      Section {
        Text("Reading and listening positions are the same on all your devices. Connect your servers to share them both ways; the newest position wins.")
          .foregroundStyle(.secondary)
      }
      if let overview {
        SettingsSyncService(service: .audiobookshelf, state: overview.services["audiobookshelf"],
                            serverKey: overview.serverKey, busy: $busy, updated: update)
        SettingsSyncService(service: .bookorbit, state: overview.services["bookorbit"],
                            serverKey: overview.serverKey, busy: $busy, updated: update)
        if overview.services.values.contains(where: \.connected) {
          Button(syncing ? "Syncing …" : "Sync now") { Task { await runSync() } }.disabled(busy)
        }
      } else if error == nil {
        ProgressView("Loading …")
      }
      if let error {
        SettingsStatus(message: error, isError: true)
        if overview == nil { Button("Retry") { Task { await load() } } }
      }
    }
    .settingsPage("Sync")
    .task { await load() }
    .refreshable { await load() }
  }

  private func load() async {
    guard !busy else { return }
    busy = true
    defer { busy = false }
    error = nil
    do { overview = try await model.client.syncStatus() }
    catch { if !model.expired(error), !Task.isCancelled { self.error = errorMessage(error) } }
  }

  private func update(_ result: SyncOverview) { overview = result }

  @State private var syncing = false

  private func runSync() async {
    guard !busy else { return }
    busy = true
    syncing = true
    error = nil
    defer { busy = false; syncing = false }
    do {
      try await model.syncPositions(pull: false)
      overview = try await model.client.syncNow()
      try await model.syncPositions()
    } catch { if !model.expired(error), !Task.isCancelled { self.error = errorMessage(error) } }
  }
}

private struct SettingsSyncService: View {
  let service: SyncService
  let state: ServiceState?
  let serverKey: Bool
  @Binding var busy: Bool
  let updated: (SyncOverview) -> Void
  @Environment(AppModel.self) private var model
  @State private var address = ""
  @State private var key = ""
  @State private var username = ""
  @State private var password = ""
  @State private var confirmDisconnect = false
  @State private var working: String?
  @State private var error: String?

  private var name: String { service == .audiobookshelf ? "Audiobookshelf" : "BookOrbit" }

  var body: some View {
    Section(name) {
      if let state, state.connected {
        Text(state.signin ? "Connected through your sign-in" :
              (state.name.isEmpty ? "Connected" : "Connected as \(state.name)"))
        if let status = state.status {
          if status.ok {
            SettingsStatus(message: summary(status))
          } else if let error = status.error {
            SettingsStatus(message: error, isError: true)
          }
        }
        Button("Disconnect", role: .destructive) { confirmDisconnect = true }
          .confirmationDialog("Disconnect \(name)?", isPresented: $confirmDisconnect, titleVisibility: .visible) {
            Button("Disconnect", role: .destructive) { Task { await submit(disconnect: true) } }
            Button("Cancel", role: .cancel) {}
          } message: {
            Text("Positions are no longer exchanged. Nothing is deleted on either side.")
          }
      } else {
        Text("Not connected").foregroundStyle(.secondary)
        TextField("Server address", text: $address).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
        SecureField(service == .bookorbit && serverKey ? "API key (empty: use the server's key)" : "API key", text: $key)
        if service == .audiobookshelf {
          TextField("or username", text: $username).textInputAutocapitalization(.never).autocorrectionDisabled()
          SecureField("and password", text: $password)
        }
        Button("Connect") { Task { await submit(disconnect: false) } }
      }
      if let working { ProgressView(working) }
      if let error { SettingsStatus(message: error, isError: true) }
    }
    .disabled(busy)
    .task(id: state) {
      address = state?.url ?? ""
      key = ""
      username = ""
      password = ""
    }
  }

  private func summary(_ status: SyncStatus) -> String {
    let date = Date(timeIntervalSince1970: Double(status.at) / 1000)
    let matched = status.matched.map { "\($0) \($0 == 1 ? "title" : "titles") matched · " } ?? ""
    return matched + "last synced " + date.formatted(date: .omitted, time: .shortened)
  }

  private func submit(disconnect: Bool) async {
    guard !busy else { return }
    busy = true
    error = nil
    working = disconnect ? "Please wait …" : "Connecting and matching your library …"
    defer { busy = false; working = nil }
    do {
      if disconnect {
        updated(try await model.client.disconnectSync(service))
      } else {
        updated(try await model.client.connectSync(service, url: address, token: key,
                                                   username: username, password: password))
        try await model.syncPositions()
      }
    } catch { if !model.expired(error), !Task.isCancelled { self.error = errorMessage(error) } }
  }
}
