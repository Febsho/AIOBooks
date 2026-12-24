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
        Text("Reading positions, bookmarks, preferences and statistics stay in sync across devices.")
          .foregroundStyle(.secondary)
        Button(busy ? "Syncing …" : "Sync now") { Task { await runSync() } }
          .disabled(busy || model.offline)
        if model.offline { Text("Offline changes will sync when you reconnect.").font(.footnote) }
      }
      if let overview {
        Section("Server sync") {
          status("Audiobookshelf", state: overview.services["audiobookshelf"])
          status("BookOrbit", state: overview.services["bookorbit"])
        }
      }
      if let error { SettingsStatus(message: error, isError: true) }
    }
    .settingsPage("Sync")
    .task { await load() }
    .refreshable { await load() }
  }

  private func status(_ name: String, state: ServiceState?) -> some View {
    LabeledContent(name, value: state?.connected == true ? "Connected" : "Not connected")
  }

  private func load() async {
    guard !model.offline else { return }
    do { overview = try await model.client.syncStatus() }
    catch ClientError.http(404, _) {}
    catch { if !model.expired(error), !Task.isCancelled { self.error = errorMessage(error) } }
  }

  private func runSync() async {
    guard !busy else { return }
    busy = true
    error = nil
    defer { busy = false }
    do {
      try await model.syncPositions(pull: false)
      if overview?.services.values.contains(where: \.connected) == true {
        overview = try await model.client.syncNow()
      }
      try await model.syncPositions()
      await model.settings.sync(model)
      await model.account.sync(model)
      await model.saved.load(model)
    } catch { if !model.expired(error), !Task.isCancelled { self.error = errorMessage(error) } }
  }
}
