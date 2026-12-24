import AIOBooksKit
import SwiftUI

struct TrackerListView: View {
  let service: String
  var query: String? = nil
  @Environment(AppModel.self) private var model
  @State private var ownQuery = ""
  @State private var entries: [TrackerEntry]?
  @State private var error: String?
  @State private var lookup: String?
  @State private var discovery: Task<Void, Never>?
  private let groups = [("reading", "In progress"), ("planned", "Planned"),
                        ("completed", "Completed"), ("paused", "Paused and dropped")]
  private var tracker: TrackerService? { TrackerService(rawValue: service) }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 16) {
        if query == nil {
          TextField("Find a title or author", text: $ownQuery)
            .textFieldStyle(.roundedBorder).accessibilityLabel("Search library")
        }
        if let lookup { ProgressView("Looking up “\(lookup)” …") }
        if let error {
          ErrorView(message: error) { Task { await load() } }
        } else if let entries {
          contents(entries)
        } else if let tracker {
          CatalogShelfPlaceholder().accessibilityLabel("Loading your \(tracker.settingsName) list")
        }
      }
      .padding()
      .frame(maxWidth: 1050)
      .frame(maxWidth: .infinity)
    }
    .task(id: model.tracking.accounts[service].map { service + "/" + $0 }) { await load(clear: true) }
    .refreshable { await load() }
    .onDisappear { discovery?.cancel() }
  }

  @ViewBuilder private func contents(_ entries: [TrackerEntry]) -> some View {
    if entries.isEmpty {
      ContentUnavailableView {
        Label("Your tracking list is empty", systemImage: "books.vertical")
      } actions: {
        Button("Browse Discovery") { model.router.tab = .discovery }.buttonStyle(.glass)
      }
    } else {
      let search = (query ?? ownQuery).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
      let matches = entries.filter {
        search.isEmpty || ([$0.title] + $0.names + $0.authors).joined(separator: " ").lowercased().contains(search)
      }
      if matches.isEmpty {
        Label("No matching titles", systemImage: "magnifyingglass").foregroundStyle(.secondary)
      }
      Text("\(matches.count) \(matches.count == 1 ? "title" : "titles") on \(tracker?.settingsName ?? service)")
        .foregroundStyle(.secondary)
      ForEach(groups, id: \.0) { status, label in
        let group = matches.filter { $0.status == status }
        if !group.isEmpty {
          Text("\(label) · \(group.count)").font(.shelfHeading).accessibilityAddTraits(.isHeader)
          LazyVGrid(columns: [GridItem(.adaptive(minimum: 280), alignment: .top)], alignment: .leading, spacing: 14) {
            ForEach(group, id: \.id) { entry in
              let item = localCopy(entry)
              let source = "tracker/\(service)/\(entry.id)"
              SettingsTrackerCard(entry: entry, item: item, source: source,
                                  trackerName: tracker?.settingsName ?? service) {
                if let item { Task { await open(entry, item: item, source: source) } }
                else { startDiscovery(entry) }
              } download: {
                startDiscovery(entry)
              }
              .rise(lazyCell: true)
            }
          }
        }
      }
    }
  }

  private func load(clear: Bool = false) async {
    guard let tracker else { entries = []; return }
    guard model.tracking.accounts[service] != nil else { entries = []; return }
    if clear { entries = nil }
    error = nil
    do {
      let result = try await model.client.trackerList(tracker)
      if !Task.isCancelled {
        var ids = Set<Int>()
        entries = result.entries.filter { ids.insert($0.id).inserted }
      }
    } catch { if !Task.isCancelled { model.expired(error); self.error = errorMessage(error) } }
  }

  private func localCopy(_ entry: TrackerEntry) -> LibraryItem? {
    if let linked = model.titles.first(where: { entry.local.contains($0.id) }) { return linked }
    let names = Set((entry.names + [entry.title]).map(settingsTrackerPlain))
    let words = Set(entry.authors.flatMap { settingsTrackerPlain($0).split(separator: " ") })
    return model.titles.first { item in
      let main = item.title.split(separator: #/:| [-–—] /#).first.map(String.init) ?? item.title
      let titles = [item.title, main].map(settingsTrackerPlain)
      return entry.kinds.contains(item.kind) && titles.contains { !$0.isEmpty && names.contains($0) } &&
        (words.isEmpty || item.author.isEmpty || item.author.split(separator: ",").contains { author in
          settingsTrackerPlain(String(author)).split(separator: " ").last.map(words.contains) ?? false
        })
    }
  }

  private func open(_ entry: TrackerEntry, item: LibraryItem, source: String) async {
    if service == "anilist", let next = entry.next, next > 0,
       await model.progress.position(for: item.id) == nil {
      let pattern = "(?<![\\d.])0*\(next)(?!\\d)"
      if let index = item.files.firstIndex(where: { file in
        (file.name as NSString).deletingPathExtension.range(of: pattern, options: .regularExpression) != nil
      }) {
        do {
          let fraction = Double(index) / Double(item.files.count)
          try await model.progress.save(itemID: item.id, kind: item.kind,
                                        position: Position(done: fraction, file: index, value: 0))
          await model.refreshPositions()
        } catch { model.report(error) }
      }
    }
    guard model.router.tab == .library, !Task.isCancelled else { return }
    model.open(item, source: source)
  }

  private func startDiscovery(_ entry: TrackerEntry) {
    guard lookup == nil else { return }
    discovery = Task { await discover(entry) }
  }

  private func discover(_ entry: TrackerEntry) async {
    guard lookup == nil else { return }
    if entry.kinds.contains(.manga) {
      lookup = entry.title
      defer { lookup = nil }
      do {
        let books = try await model.catalog.search(entry.title, kind: .manga, client: model.client)
        try Task.checkCancellation()
        let names = Set((entry.names + [entry.title]).map(settingsTrackerPlain))
        if let book = books.first(where: { names.contains(settingsTrackerPlain($0.title)) }) ?? books.first {
          model.router.detail(book)
          return
        }
      } catch {
        if model.expired(error) || Task.isCancelled { return }
      }
    }
    if !Task.isCancelled { model.router.search(entry.title) }
  }
}

private func settingsTrackerPlain(_ string: String) -> String {
  string.decomposedStringWithCompatibilityMapping.lowercased()
    .replacingOccurrences(of: #"\p{M}"#, with: "", options: .regularExpression)
    .replacingOccurrences(of: #"\([^)]*\)|\[[^\]]*\]"#, with: " ", options: .regularExpression)
    .replacingOccurrences(of: #"[^\p{L}\p{N}]+"#, with: " ", options: .regularExpression)
    .trimmingCharacters(in: .whitespaces)
}

private struct SettingsTrackerCard: View {
  let entry: TrackerEntry
  let item: LibraryItem?
  let source: String
  let trackerName: String
  let open: () -> Void
  let download: () -> Void
  @ScaledMetric(relativeTo: .body) private var coverWidth = 68.0

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      ViewThatFits(in: .horizontal) {
        HStack(alignment: .top, spacing: 12) { cover; info }
        VStack(alignment: .leading, spacing: 12) { cover; info }
      }
      ViewThatFits(in: .horizontal) {
        HStack { actions }
        VStack(alignment: .leading) { actions }
      }
      .buttonStyle(.bordered)
    }
    .padding(14)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(.quaternary, in: .rect(cornerRadius: 18))
  }

  private var cover: some View {
    Button(action: open) {
      CoverView(path: entry.cover, title: entry.title, author: entry.authors.joined(separator: ", "),
                kind: item?.kind ?? entry.kinds.first ?? .ebook, source: source, fixedRatio: 2 / 3)
        .frame(width: coverWidth)
    }
    .buttonStyle(.plain)
    .accessibilityLabel(entry.title)
  }

  private var info: some View {
    VStack(alignment: .leading, spacing: 5) {
      Text(entry.title).font(.headline)
      if !entry.authors.isEmpty { Text(entry.authors.joined(separator: ", ")).foregroundStyle(.secondary) }
      if !entry.progress.isEmpty { Text(entry.progress).font(.subheadline) }
      if let percent = entry.percent, percent.isFinite {
        ProgressView(value: min(1, max(0, percent))).accessibilityLabel(entry.progress)
      }
    }
  }

  @ViewBuilder private var actions: some View {
    if let item { Button(item.kind == .audio ? "▶ Listen" : "Read", action: open) }
    Button(entry.kinds.contains(.manga) ? "Get chapters" : "Download", action: download)
    if let url = URL(string: entry.url), url.scheme == "https", url.host() != nil {
      Link(destination: url) { Image(systemName: "arrow.up.right") }
        .accessibilityLabel("Open on \(trackerName)")
    }
  }
}
