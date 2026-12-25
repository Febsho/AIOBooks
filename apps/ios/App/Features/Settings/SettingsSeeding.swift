import AIOBooksKit
import SwiftUI
import UniformTypeIdentifiers

/// The torrents in the server's qBittorrent.
struct SeedingView: View {
  @Environment(AppModel.self) private var model
  @State private var torrents: [Torrent]?
  @State private var magnet = ""
  @State private var message: String?
  @State private var busy = false
  @State private var picking = false
  @State private var removing: Torrent?

  var body: some View {
    Form {
      Section {
        if let torrents {
          if torrents.isEmpty { Text("No torrents yet").foregroundStyle(.secondary) }
          ForEach(torrents) { row($0) }
        } else {
          Text(busy ? "Loading …" : "Not available").foregroundStyle(.secondary)
        }
      } header: {
        Text("Torrents")
      } footer: {
        Text("Torrents from your search stay in qBittorrent and keep seeding.")
      }
      Section("Add a torrent") {
        TextField("Magnet link", text: $magnet)
          .textInputAutocapitalization(.never).autocorrectionDisabled()
        Button("Add magnet link") {
          let link = magnet.trimmingCharacters(in: .whitespacesAndNewlines)
          Task { await run { try await model.client.addMagnet(link); magnet = "" } }
        }.disabled(magnet.isEmpty)
        Button("Add torrent file") { picking = true }
      }
      if let message { SettingsStatus(message: message, isError: true) }
    }
    .disabled(busy)
    .settingsPage("Seeding")
    .refreshable { await run {} }
    .task { await run {} }
    .fileImporter(isPresented: $picking,
                  allowedContentTypes: [UTType(filenameExtension: "torrent") ?? .data]) { result in
      guard case .success(let url) = result else { return }
      Task {
        await run {
          let scoped = url.startAccessingSecurityScopedResource()
          defer { if scoped { url.stopAccessingSecurityScopedResource() } }
          try await model.client.addTorrentFile(Data(contentsOf: url))
        }
      }
    }
    .confirmationDialog("Remove torrent?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                        titleVisibility: .visible, presenting: removing) { torrent in
      Button("Remove", role: .destructive) {
        Task { await run { try await model.client.torrentAction("delete", hash: torrent.hash) } }
      }
    } message: { torrent in
      Text("\(torrent.name) stops seeding. The downloaded files are kept.")
    }
  }

  private func row(_ torrent: Torrent) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      Text(torrent.name)
      Text([torrent.stateName,
            torrent.done ? "seeded for \(span(torrent.seedingTime))" : "\(Int(torrent.progress * 100))%",
            torrent.upspeed > 0 ? "↑ \(ByteCountFormatter.string(fromByteCount: torrent.upspeed, countStyle: .file))/s" : ""]
        .filter { !$0.isEmpty }.joined(separator: " · "))
        .font(.caption).foregroundStyle(.secondary)
      if !torrent.done { ProgressView(value: min(1, max(0, torrent.progress))) }
      HStack {
        Button(torrent.paused ? "Resume" : "Pause") {
          Task { await run { try await model.client.torrentAction(torrent.paused ? "resume" : "pause", hash: torrent.hash) } }
        }
        Button("Remove", role: .destructive) { removing = torrent }
      }.buttonStyle(.bordered)
    }
  }

  private func span(_ seconds: Int64) -> String {
    Duration.seconds(seconds).formatted(.units(allowed: [.days, .hours, .minutes], width: .narrow, maximumUnitCount: 2))
  }

  private func run(_ operation: () async throws -> Void) async {
    guard !busy, model.active else { return }
    busy = true
    message = nil
    defer { busy = false }
    do {
      try await operation()
      torrents = try await model.client.torrents()
    } catch {
      if !model.expired(error) { message = errorMessage(error) }
    }
  }
}
