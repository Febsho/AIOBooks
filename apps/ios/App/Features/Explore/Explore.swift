import AIOBooksKit
import SwiftUI

/// The page of a title in the library.
struct OwnedDetail: View {
  let id: String
  @Environment(AppModel.self) private var model
  @Environment(\.adaptiveLayout) private var viewport
  @Environment(\.dynamicTypeSize) private var type
  @State private var metadata: Metadata = [:]
  @State private var actions = LibraryActionState()

  var body: some View {
    // Another version may take over while the page is open, also after deleting one.
    if let item = (model.library.first { $0.id == id }).map(model.current) ?? remaining {
      page(item)
        .onAppear { work = WorkKey.key(item) }
    } else {
      ContentUnavailableView("This title is no longer in your library", systemImage: "books.vertical")
    }
  }

  @State private var work = ""
  private var remaining: LibraryItem? {
    work.isEmpty ? nil : model.library.first { WorkKey.key($0) == work }.map(model.current)
  }

  private func page(_ item: LibraryItem) -> some View {
    let wide = viewport.isWide && !type.isAccessibilitySize
    let layout = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: 28))
      : AnyLayout(VStackLayout(alignment: .leading, spacing: 18))
    return ScrollView {
      layout {
        LibraryCover(item: item, source: "owned/" + item.id, pixelLimit: 800)
          .frame(maxWidth: wide ? 250 : 210).frame(maxWidth: wide ? 250 : .infinity)
        VStack(alignment: .leading, spacing: 18) {
          VStack(alignment: .leading, spacing: 4) {
            Text(item.title).font(.bookHeading).accessibilityAddTraits(.isHeader)
            AuthorLink(name: item.author, kind: item.kind)
          }
          LibraryPrimaryActions(item: item)
          StarRow(item: item)
          SwitchFormatButton(item: item)
          if let description = metadata["description"], !description.isEmpty { CatalogDescription(text: description) }
          VersionsSection(item: item, actions: actions)
          Button("Find another version", systemImage: "plus.magnifyingglass") { model.router.search(item.title) }
            .buttonStyle(.glass).disabled(model.offline)
          ExploreLinks(title: item.title, author: item.author, kind: item.kind,
                       series: metadata["series"] ?? item.facets["series"],
                       subjects: names(metadata["genres"] ?? item.facets["genres"]))
        }.frame(maxWidth: .infinity, alignment: .leading)
      }.padding(16).frame(maxWidth: wide ? 1000 : 720, alignment: .leading).frame(maxWidth: .infinity)
    }.livingCanvas().navigationTitle(item.medium).navigationBarTitleDisplayMode(.inline)
      .toolbar {
        Menu("More", systemImage: "ellipsis.circle") { LibraryMenu(item: item, state: actions, details: false) }
      }
      .libraryActions(actions)
      .task(id: item.id) {
        guard !model.offline else { return }
        do { metadata = try await model.client.readMetadata(itemID: item.id).values }
        catch { _ = model.expired(error) }
      }
  }
}

/// Read or listen first, then mark as finished.
struct LibraryPrimaryActions: View {
  let item: LibraryItem
  @Environment(AppModel.self) private var model

  var body: some View {
    let started = model.status(item) == .started
    let verb = item.kind == .audio ? "listening" : "reading"
    VStack(alignment: .leading, spacing: 10) {
      Button { model.requestPlay(item) } label: {
        Label(started ? "Continue \(verb)" : item.kind == .audio ? "Listen" : "Read",
              systemImage: item.kind == .audio ? "play.fill" : "book.fill")
          .font(.headline).foregroundStyle(.black).frame(maxWidth: .infinity, minHeight: 34)
      }.buttonStyle(.glassProminent).frame(maxWidth: 440)
      FinishTitleButton(item: item).buttonStyle(.glass)
    }
  }
}

private func names(_ value: String?) -> [String] {
  (value ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
    .filter { !$0.isEmpty }
}

struct AuthorLink: View {
  let name: String
  var loading = false
  let kind: BookKind
  var seed: Book? = nil
  var body: some View {
    if name.isEmpty {
      Text(loading ? "Looking up author …" : "Unknown author").foregroundStyle(.secondary)
    } else {
      ForEach(names(name), id: \.self) { author in
        NavigationLink(value: Route.author(AuthorPage(name: author, kind: kind, seed: seed))) {
          HStack { Text(author).multilineTextAlignment(.leading); Image(systemName: "chevron.right").font(.caption) }
            .frame(minHeight: 44).contentShape(Rectangle())
        }
      }
    }
  }
}

/// "Reading order" and "More like this" of a title. Rows without titles do not appear.
struct ExploreLinks: View {
  var id: String? = nil
  let title: String
  let author: String
  let kind: BookKind
  let series: String?
  let subjects: [String]
  /// The details of a catalog title arrive later and make the lookup better.
  var ready = true
  @Environment(AppModel.self) private var model
  @State private var loading = true
  @State private var order: [(name: String, entries: [TitleEntry])] = []
  @State private var similar: [TitleEntry] = []

  private struct Key: Equatable {
    let id: String?
    let title: String
    let author: String
    let series: String?
    let subjects: [String]
    let ready: Bool
    let offline: Bool
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 22) {
      ForEach(order, id: \.name) { group in
        EntryRail(title: group.name, entries: group.entries, source: "related/\(title)/" + group.name)
      }
      if !similar.isEmpty {
        EntryRail(title: "More like this", entries: similar, source: "related/\(title)/similar")
      }
      if loading, order.isEmpty, similar.isEmpty {
        VStack(alignment: .leading, spacing: 9) {
          Text("More like this").font(.shelfHeading)
          CatalogShelfPlaceholder().frame(maxWidth: 420)
        }.accessibilityLabel("Loading related titles")
      }
    }
    .task(id: Key(id: id, title: title, author: author, series: series, subjects: subjects, ready: ready,
                  offline: model.offline)) {
      guard ready else { return }
      await load()
    }
  }

  private func load() async {
    loading = true
    // A slow provider must not keep the placeholder up for ever.
    let limit = Task { try await Task.sleep(for: .seconds(30)); loading = false }
    defer { limit.cancel(); loading = false }
    if !model.offline {
      do {
        let related = try await model.client.related(id: id, title: title, author: author, kind: kind,
                                                     series: series, subjects: subjects)
        guard !Task.isCancelled else { return }
        show(related)
        return
      } catch {
        if Task.isCancelled || model.expired(error) { return }
      }
    }
    let found = await RelatedFallback(title: title, author: names(author).first ?? "", kind: kind,
                                      series: names(series).first, subject: subjects.first).load(model)
    guard !Task.isCancelled else { return }
    order = found.order.isEmpty ? [] : [("Reading order", found.order)]
    similar = found.similar
  }

  private func show(_ related: RelatedTitles) {
    order = related.order.enumerated().map { index, group in
      let listed = id != nil && group.works.contains { $0.book?.id == id }
      let entries = group.works.enumerated().map { place, work in
        var entry = TitleEntry(id: "\(place)/" + work.title, title: work.title, author: work.book?.author ?? "",
                               kind: work.book?.kind ?? kind)
        entry.book = work.book
        entry.number = work.number
        entry.label = work.label
        entry.item = owned(work.title, author: entry.author, kind: entry.kind)
        // The id decides where the list has it. Another work may only share the title.
        entry.current = listed ? work.book?.id == id : isCurrent(work.title, entry.author, entry.kind)
        return entry
      }
      return (group.name.isEmpty ? "Reading order" + (index == 0 ? "" : " \(index + 1)") : group.name, entries)
    }
    // Equal names would share one row.
    var seen = Set<String>()
    order = order.filter { seen.insert($0.name).inserted }
    similar = catalogUnique(related.similar).filter { $0.id != id && !isCurrent($0.title, $0.author, $0.kind) }.map { TitleEntry($0) }
  }

  private func isCurrent(_ other: String, _ writer: String, _ type: BookKind) -> Bool {
    type == kind && same(other, title) && WorkKey.sameAuthor(writer, author)
  }

  /// Without an author, the title counts only when it is the author of this page or the only one of that name.
  private func owned(_ title: String, author writer: String, kind: BookKind) -> LibraryItem? {
    let matches = model.titles.filter { $0.kind == kind && same($0.title, title) && WorkKey.sameAuthor($0.author, writer) }
    guard writer.isEmpty, matches.count > 1 else { return matches.first }
    return matches.first { !$0.author.isEmpty && !author.isEmpty && WorkKey.sameAuthor($0.author, author) }
  }
  private func same(_ a: String, _ b: String) -> Bool { SavedLibrary.normalized(a) == SavedLibrary.normalized(b) }
}

/// For servers without /related and without a connection: the library, public order lists and the catalog.
@MainActor private struct RelatedFallback {
  let title: String
  let author: String
  let kind: BookKind
  let series: String?
  let subject: String?

  func load(_ model: AppModel) async -> (order: [TitleEntry], similar: [TitleEntry]) {
    let name = series ?? title.replacing(/(?:,?\s*)(?:#|[Vv]ol\.?\s*)[0-9]+\s*$/, with: "")
    let library = model.titles.filter { $0.kind == kind }
    let owned = library.filter { item in
      SavedLibrary.normalized(item.facets["series"] ?? "").contains(SavedLibrary.normalized(name))
        || item.title.localizedCaseInsensitiveContains(name)
    }.sorted { (AppModel.seriesInfo($0)?.number ?? .infinity) < (AppModel.seriesInfo($1)?.number ?? .infinity) }
    var order = owned.map { item in
      var entry = TitleEntry(item)
      entry.number = AppModel.seriesInfo(item)?.number
      entry.current = same(item.title, title) && WorkKey.sameAuthor(item.author, author)
      return entry
    }
    var similar = library.filter { item in
      !(same(item.title, title) && WorkKey.sameAuthor(item.author, author)) && ((!author.isEmpty && item.author.localizedCaseInsensitiveContains(author))
        || subject.map { names(item.facets["genres"]).contains($0) } ?? false)
    }.map { TitleEntry($0) }
    if !model.offline {
      async let groups = try? ReadingOrder.shared.groups(for: name, kind: kind)
      async let hits = try? model.catalog.search(subject ?? (author.isEmpty ? title : author), kind: kind, client: model.client)
      for work in (await groups ?? []).flatMap(\.works) where !order.contains(where: { same($0.title, work.title) }) {
        var entry = TitleEntry(id: "order/" + work.title, title: work.title, kind: kind)
        entry.number = work.number.map(Double.init)
        entry.current = same(work.title, title)
        order.append(entry)
      }
      similar += catalogUnique(await hits ?? []).filter { book in
        !(same(book.title, title) && WorkKey.sameAuthor(book.author, author))
          && !similar.contains { same($0.title, book.title) && WorkKey.sameAuthor($0.author, book.author) }
      }.map { TitleEntry($0) }
    }
    return (order.count > 1 ? order : [], similar)
  }

  private func same(_ a: String, _ b: String) -> Bool { SavedLibrary.normalized(a) == SavedLibrary.normalized(b) }
}
