import AIOBooksKit
import SwiftUI

struct AdminPanel: View {
  @Environment(AppModel.self) private var model
  @State private var tab = "overview"
  @State private var overview: JSONObject = [:]
  @State private var users: JSONObject = [:]
  @State private var analytics: JSONObject = [:]
  @State private var sources: JSONObject = [:]
  @State private var errors: JSONObject = [:]
  @State private var error: String?
  @State private var cache = 96
  @State private var ahead = 8
  @State private var userAgent = "AIOBooks/1.1"
  @State private var status = ""

  private let tabs = [("overview", "Overview"), ("streams", "Streams"), ("engine", "Engine"),
                      ("users", "Users"), ("analytics", "Analytics"), ("sources", "Sources"),
                      ("errors", "Errors"), ("engine-settings", "Settings")]

  var body: some View {
    List {
      if let error { Text(error).foregroundStyle(.red) }
      LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 8)], alignment: .leading, spacing: 8) {
        ForEach(Array(tabs.enumerated()), id: \.offset) { _, item in
          Button(item.1) { tab = item.0 }
            .buttonStyle(.glass)
            .opacity(tab == item.0 ? 1 : 0.7)
        }
      }
      .listRowBackground(Color.clear)
      switch tab {
      case "users": usersSection
      case "analytics": analyticsSection
      case "sources": sourcesSection
      case "errors": errorsSection
      case "engine-settings": settingsSection
      case "streams":
        streamsSection
        jobsSection
      case "engine":
        providersSection
        engineSection
        torrentSection
      default:
        overviewSection
        providersSection
        engineSection
        torrentSection
        streamsSection
        jobsSection
      }
    }
    .navigationTitle("Admin")
    .task(id: tab) { await load() }
    .refreshable { await load() }
  }

  private var overviewSection: some View {
    Section("Server") {
      labeled("Live streams", String(streams.filter { int($0["active"]) == 1 }.count))
      labeled("Jobs", String(jobs.count))
      labeled("Library", number(library["total"]) + " · " + number(library["streamed"]) + " streamed")
      labeled("CPU load", metric(machine["load"]))
      labeled("Memory", bytes(memory["used"]) + " / " + bytes(memory["total"]))
    }
  }

  private var engineSection: some View {
    Section("Usenet engine") {
      labeled("Received · 1 min", bytes(engine["bytes"]))
      labeled("Speed", bytes(engine["speed"]) + "/min")
      labeled("Streamed", bytes(engine["streamedBytes"]))
      labeled("Downloaded", bytes(engine["downloadedBytes"]))
      labeled("Received · total", bytes(engine["totalBytes"]))
      labeled("Articles · 1 min", number(engine["articles"]))
      labeled("In flight", number(engine["pending"]))
      labeled("Cache hits", hitRate)
      labeled("RAM cache", bytes(engine["cache"]) + " / " + bytes(engine["limit"]))
      labeled("Failed articles", number(engine["failed"]))
    }
  }

  private var torrentSection: some View {
    Section("Torrent engine") {
      labeled("Status", int(torrent["available"]) == 1 ? "qBittorrent connected" : "qBittorrent is not reachable")
      labeled("Torrents", number(torrent["torrents"]))
      labeled("Download", bytes(torrent["download"]) + "/s")
      labeled("Upload", bytes(torrent["upload"]) + "/s")
      labeled("Fetched", bytes(torrent["downloaded"]) + " / " + bytes(torrent["size"]))
    }
  }

  private var streamsSection: some View {
    Section("Live streams") {
      if streams.isEmpty { Text("No title is being read or played right now.").foregroundStyle(.secondary) }
      ForEach(Array(streams.enumerated()), id: \.offset) { _, row in
        VStack(alignment: .leading, spacing: 4) {
          Text(text(row["title"])).font(.headline)
          Text([text(row["name"]), text(row["source"]), bytes(row["sent"])].filter { !$0.isEmpty && $0 != "—" }.joined(separator: " · "))
            .font(.caption).foregroundStyle(.secondary)
          if let size = int(row["size"]), size > 0 {
            ProgressView(value: Double(int(row["sent"]) ?? 0), total: Double(size))
          }
        }
      }
    }
  }

  private var jobsSection: some View {
    Section("Engine jobs") {
      if jobs.isEmpty { Text("No download or repair is running.").foregroundStyle(.secondary) }
      ForEach(Array(jobs.enumerated()), id: \.offset) { _, row in
        VStack(alignment: .leading, spacing: 4) {
          Text(text(row["title"])).font(.headline)
          Text([text(row["engine"]), text(row["status"]), text(row["detail"])].filter { !$0.isEmpty }.joined(separator: " · "))
            .font(.caption).foregroundStyle(.secondary)
          if let progress = int(row["progress"]) {
            ProgressView(value: Double(progress), total: 100)
          }
        }
      }
    }
  }

  private var providersSection: some View {
    Section("Download servers") {
      if servers.isEmpty { Text("No download server is configured.").foregroundStyle(.secondary) }
      ForEach(Array(servers.enumerated()), id: \.offset) { _, row in
        labeled(text(row["name"]).isEmpty ? "Download server" : text(row["name"]), providerDetail(row))
      }
    }
  }

  @ViewBuilder private var usersSection: some View {
    let pending = objects(users["pending"])
    let rows = objects(users["users"])
    if !pending.isEmpty {
      Section("Waiting for approval") {
        ForEach(Array(pending.enumerated()), id: \.offset) { _, row in
          labeled(text(row["name"]), "Requested")
        }
      }
    }
    Section("Profiles") {
      if rows.isEmpty { Text("No profiles yet.").foregroundStyle(.secondary) }
      ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
        labeled(text(row["name"]) + (int(row["host"]) == 1 ? " · Host" : int(row["admin"]) == 1 ? " · Admin" : ""),
                duration(row["seconds"]) + " · " + number(row["pages"]) + " pages")
      }
    }
  }

  @ViewBuilder private var analyticsSection: some View {
    Section("Most read titles") {
      let titles = objects(analytics["titles"])
      if titles.isEmpty { Text("Reading history appears here after someone opens a title.").foregroundStyle(.secondary) }
      ForEach(Array(titles.enumerated()), id: \.offset) { _, row in
        labeled(text(row["title"]), duration(row["seconds"]) + " · " + number(row["pages"]) + " pages")
      }
    }
    Section("Per profile") {
      let rows = objects(analytics["users"])
      if rows.isEmpty { Text("No profile has recorded time yet.").foregroundStyle(.secondary) }
      ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
        labeled(text(row["name"]), duration(row["seconds"]) + " · " + number(row["pages"]) + " pages")
      }
    }
  }

  @ViewBuilder private var sourcesSection: some View {
    Section("Indexer and source queries") {
      let rows = objects(sources["queries"])
      if rows.isEmpty { Text("Outbound source queries will show up after the next search.").foregroundStyle(.secondary) }
      ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
        labeled(text(row["source"]), number(row["queries"]) + " queries · " + number(row["latency"]) + " ms")
      }
    }
    Section("Pulls and fallbacks") {
      let rows = objects(sources["pulls"])
      if rows.isEmpty { Text("No download or stream pull has been recorded yet.").foregroundStyle(.secondary) }
      ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
        labeled(text(row["source"]) + " · " + text(row["event"]), number(row["n"]) + " attempts · " + number(row["latency"]) + " ms")
      }
    }
  }

  private var errorsSection: some View {
    Section("Recent errors") {
      let rows = objects(errors["errors"])
      if rows.isEmpty { Text("No errors in the event log.").foregroundStyle(.secondary) }
      ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
        labeled(text(row["source"]).isEmpty ? (text(row["title"]).isEmpty ? text(row["event"]) : text(row["title"])) : text(row["source"]),
                [text(row["name"]), text(row["event"]), text(row["detail"])].filter { !$0.isEmpty }.joined(separator: " · "))
      }
    }
  }

  private var settingsSection: some View {
    Section("Docker · Streaming") {
      Stepper("RAM cache \(cache) MiB", value: $cache, in: 16...512, step: 16)
      Stepper("Read ahead \(ahead)", value: $ahead, in: 0...8)
      TextField("Indexer User-Agent", text: $userAgent)
      Button("Apply") { Task { await save() } }
      if !status.isEmpty { Text(status).font(.footnote).foregroundStyle(.secondary) }
    }
  }

  private var engine: JSONObject {
    if case let .object(value) = overview["engine"] { return value }
    return [:]
  }
  private var torrent: JSONObject {
    if case let .object(value) = overview["torrent"] { return value }
    return [:]
  }
  private var library: JSONObject {
    if case let .object(value) = overview["library"] { return value }
    return [:]
  }
  private var machine: JSONObject {
    if case let .object(value) = overview["machine"] { return value }
    return [:]
  }
  private var memory: JSONObject {
    if case let .object(value) = machine["memory"] { return value }
    return [:]
  }
  private var streams: [JSONObject] { objects(overview["streams"]) }
  private var jobs: [JSONObject] { objects(overview["jobs"]) }
  private var servers: [JSONObject] { objects(engine["servers"]) }
  private var hitRate: String {
    let hits = int(engine["hits"]) ?? 0, misses = int(engine["misses"]) ?? 0
    let total = hits + misses
    return total == 0 ? "—" : "\(hits * 100 / total)%"
  }

  private func objects(_ value: JSONValue?) -> [JSONObject] {
    if case let .array(rows) = value {
      return rows.compactMap { if case let .object(row) = $0 { return row } else { return nil } }
    }
    return []
  }
  private func labeled(_ title: String, _ value: String) -> some View {
    LabeledContent(title, value: value.isEmpty ? "—" : value)
  }
  private func number(_ value: JSONValue?) -> String {
    int(value).map(String.init) ?? "—"
  }
  private func metric(_ value: JSONValue?) -> String {
    switch value {
    case .integer(let n): String(n)
    case .number(let n): n.rounded() == n ? String(Int(n)) : String(format: "%.2f", n)
    case .string(let text): text
    default: "—"
    }
  }
  private func text(_ value: JSONValue?) -> String {
    if case let .string(text) = value { return text }
    return ""
  }
  private func int(_ value: JSONValue?) -> Int? {
    switch value {
    case .integer(let n): Int(n)
    case .number(let n): Int(n)
    case .bool(let flag): flag ? 1 : 0
    default: nil
    }
  }
  private func bytes(_ value: JSONValue?) -> String {
    let n: Double
    switch value {
    case .integer(let v): n = Double(v)
    case .number(let v): n = v
    default: return "—"
    }
    return ByteCountFormatter.string(fromByteCount: Int64(n), countStyle: .file)
  }
  private func providerDetail(_ row: JSONObject) -> String {
    let role = (int(row["priority"]) ?? 0) == 0 ? "Primary" : "Backup \(int(row["priority"]) ?? 0)"
    let host = text(row["host"])
    let port = int(row["port"]) ?? 0
    let address = host.isEmpty ? "" : host + (port > 0 ? ":\(port)" : "")
    let connections = int(row["connections"]).map { "\($0) connections" } ?? ""
    let idle = "\(int(row["idle"]) ?? 0) idle"
    let traffic = bytes(row["bytes"]) + " · " + number(row["articles"]) + " articles"
    let failed = (int(row["failed"]) ?? 0) > 0 ? "\(int(row["failed"]) ?? 0) failed" : ""
    return [role, address, connections, idle, traffic, failed].filter { !$0.isEmpty }.joined(separator: " · ")
  }
  private func duration(_ value: JSONValue?) -> String {
    let seconds = max(0, int(value) ?? 0)
    let hours = seconds / 3600, minutes = (seconds % 3600) / 60
    if hours > 0 { return "\(hours)h \(minutes)m" }
    return minutes > 0 ? "\(minutes) min" : "\(seconds) sec"
  }

  private func load() async {
    do {
      switch tab {
      case "users": users = try await model.client.admin("users")
      case "analytics": analytics = try await model.client.admin("analytics")
      case "sources": sources = try await model.client.admin("sources")
      case "errors": errors = try await model.client.admin("errors")
      case "engine-settings":
        let engine = try await model.client.admin("engine")
        applyEngine(engine)
      default:
        overview = try await model.client.admin("overview")
        applyEngine(try await model.client.admin("engine"))
      }
      model.host = true
      error = nil
    } catch {
      self.error = errorMessage(error)
    }
  }

  private func applyEngine(_ engine: JSONObject) {
    if case let .object(stats) = engine["engine"] {
      if case let .integer(limit) = stats["limit"] { cache = Int(limit) / 1_048_576 }
      if case let .integer(value) = stats["ahead"] { ahead = Int(value) }
    }
    if case let .string(agent) = engine["userAgent"] { userAgent = agent }
  }

  private func save() async {
    do {
      _ = try await model.client.admin("engine", body: [
        "cacheMB": .integer(Int64(cache)), "ahead": .integer(Int64(ahead)), "userAgent": .string(userAgent)
      ])
      status = "Saved"
      await load()
    } catch { status = errorMessage(error) }
  }
}
