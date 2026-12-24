import AIOBooksKit
import SwiftUI

struct OwnedDetail: View {
  let item: LibraryItem
  @Environment(AppModel.self) private var model
  @State private var metadata: Metadata = [:]

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 18) {
        item.artwork().frame(maxWidth: 200).frame(maxWidth: .infinity)
        Text(item.title).font(.bookHeading)
        AuthorLink(name: item.author)
        Button(item.kind == .audio ? "Play" : "Read", systemImage: item.kind == .audio ? "play.fill" : "book") {
          model.open(item)
        }.buttonStyle(.glassProminent)
        FinishTitleButton(item: item).buttonStyle(.glass)
        SwitchFormatButton(item: item)
        if let description = metadata["description"] { Text(description) }
        ExploreLinks(title: item.title, author: item.author, kind: item.kind,
                     series: metadata["series"] ?? item.facets["series"],
                     subjects: names(metadata["genres"] ?? item.facets["genres"]))
      }.padding(16).frame(maxWidth: 720, alignment: .leading).frame(maxWidth: .infinity)
    }.livingCanvas().navigationTitle(item.medium).navigationBarTitleDisplayMode(.inline)
      .task(id: item.id) {
        guard !model.offline else { return }
        do { metadata = try await model.client.readMetadata(itemID: item.id).values }
        catch { _ = model.expired(error) }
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
  var seed: Book? = nil
  var body: some View {
    if name.isEmpty {
      Text(loading ? "Looking up author …" : "Unknown author").foregroundStyle(.secondary)
    } else {
      ForEach(names(name), id: \.self) { author in
        NavigationLink {
          AuthorView(name: author, seed: seed)
        } label: {
          HStack { Text(author); Image(systemName: "chevron.right").font(.caption) }
            .frame(minHeight: 44).contentShape(Rectangle())
        }
      }
    }
  }
}

struct ExploreLinks: View {
  let title: String
  let author: String
  let kind: BookKind
  let series: String?
  let subjects: [String]
  @Environment(AppModel.self) private var model

  var body: some View {
    let owned = FormatHandoff.uniqueItem(title: title, author: author, kind: kind, in: model.library)
    let seriesNames = names(series ?? owned?.facets["series"])
    let base = title.replacing(/(?:,?\s*)(?:#|[Vv]ol\.?\s*)[0-9]+\s*$/, with: "")
    let visual = kind == .comic || kind == .manga
    VStack(alignment: .leading, spacing: 18) {
      Divider()
      ForEach(seriesNames.isEmpty ? [base] : seriesNames, id: \.self) { name in
        ExploreList(query: name, mode: .series(kind), shelf: (visual ? "Reading order · " : "Series · ") + name)
      }
      ExploreList(query: subjects.first ?? names(author).first ?? title, mode: .similar(kind, title, author),
                  shelf: "More like this")
    }
  }
}

private struct Entry {
  let item: LibraryItem?
  let book: Book?
  let title: String
  var number: Int? = nil
  var editions: [String] = []
  var author: String { item?.author ?? book?.author ?? "" }
  var languages: Set<String> {
    let codes = [item?.language, book?.catalogLang, catalogText(book?.metadata["Language"])]
      .compactMap { $0?.lowercased() } + (book?.localizedTitles.keys.map { $0 } ?? []) + editions
    let aliases = ["ger": "de", "fre": "fr", "dut": "nl", "chi": "zh"]
    return Set(codes.compactMap { code in
      if let known = CatalogLanguages.options.first(where: { $0.name.lowercased() == code }) { return known.code }
      return aliases[code] ?? Locale.LanguageCode(code).identifier(.alpha2)
    })
  }
}

private struct ExploreList: View {
  enum Mode {
    case author, series(BookKind), similar(BookKind, String, String)
  }
  let query: String
  let mode: Mode
  var seed: Book? = nil
  /// A row of covers on a detail page, headed by a link to the full list.
  var shelf: String? = nil
  @Environment(AppModel.self) private var model
  @AppStorage("explore.language") private var language = ""
  @State private var books: [Book] = []
  @State private var editions: [String: [String]] = [:]
  @State private var groups: [ReadingGroup] = []
  @State private var loading = true
  @State private var failed = false

  private var kinds: [BookKind] {
    switch mode {
    case .author: [.ebook, .audio, .comic, .manga]
    case .series(let kind): kind == .ebook || kind == .audio ? [.ebook, .audio] : [kind]
    case .similar(let kind, _, _): [kind]
    }
  }

  private func matches(_ title: String, _ author: String, _ facets: Metadata) -> Bool {
    switch mode {
    case .author: return names(author).contains { $0.localizedCaseInsensitiveCompare(query) == .orderedSame }
    case .series:
      return names(facets["series"]).contains { $0.localizedCaseInsensitiveCompare(query) == .orderedSame }
        || title.localizedCaseInsensitiveContains(query)
    case .similar(_, let original, let writer):
      return !same(title, original) && (names(writer).contains(where: names(author).contains)
        || names(facets["genres"]).contains(query))
    }
  }

  private func same(_ a: String, _ b: String) -> Bool { a.localizedCaseInsensitiveCompare(b) == .orderedSame }

  private func sections() -> [(String, [Entry])] {
    var result: [(String, [Entry])] = []
    for kind in kinds {
      let library = model.library.filter { $0.kind == kind }
      let byTitle = Dictionary(grouping: library) { $0.title.lowercased() }
      var rows = library.filter { matches($0.title, $0.author, $0.facets) }
        .map { Entry(item: $0, book: nil, title: $0.title) }
      for book in books where book.kind == kind {
        if case .similar(_, let original, _) = mode, same(book.title, original) { continue }
        if rows.contains(where: { same($0.title, book.title) && same($0.author, book.author) }) { continue }
        let item = FormatHandoff.uniqueItem(title: book.title, author: book.author, kind: kind, in: byTitle[book.title.lowercased()] ?? [])
        rows.append(Entry(item: item, book: book, title: book.title, editions: editions[book.id] ?? []))
      }
      let format = CatalogKinds.plural(kind)
      for group in groups {
        let entries = group.works.map { work in
          let match = rows.first { same($0.title, work.title) }
          let owned = byTitle[work.title.lowercased()] ?? []
          let item = owned.count == 1 ? owned.first : match?.item
          return Entry(item: item, book: match?.book, title: work.title, number: work.number, editions: match?.editions ?? [])
        }
        let heading = kind == .manga ? group.name : group.name + " · " + format
        result.append((heading, entries))
        rows.removeAll { row in group.works.contains { same(row.title, $0.title) } }
      }
      if !rows.isEmpty {
        let heading: String
        if case .series = mode { heading = "Unordered matches · " + format } else { heading = format }
        result.append((heading, rows))
      }
    }
    return result
  }

  var body: some View {
    if let shelf { cards(shelf) } else { list }
  }

  private func cards(_ title: String) -> some View {
    let entries = sections().flatMap(\.1).filter { language.isEmpty || $0.languages.contains(language) }
    return VStack(alignment: .leading, spacing: 10) {
      NavigationLink {
        ExploreList(query: query, mode: mode)
      } label: {
        HStack {
          Text(title).font(.shelfHeading).lineLimit(2).multilineTextAlignment(.leading)
          Image(systemName: "chevron.right")
        }
      }
      if loading { ProgressView() }
      if !loading && entries.isEmpty {
        Text(failed ? "Couldn’t load this row." : "Nothing found yet.").font(.footnote).foregroundStyle(.secondary)
      }
      ScrollView(.horizontal) {
        LazyHStack(alignment: .top, spacing: 14) {
          ForEach(entries.prefix(30).indices, id: \.self) { i in card(entries[i]) }
        }
      }.scrollIndicators(.hidden).scrollClipDisabled()
    }
    .task { if loading { await load() } }
  }

  @ViewBuilder private func card(_ entry: Entry) -> some View {
    let label = VStack(alignment: .leading, spacing: 4) {
      Group {
        if let item = entry.item { item.artwork() }
        else if let book = entry.book { CatalogCover(book: book, source: "shelf/" + book.id) }
        else {
          RoundedRectangle(cornerRadius: 8).fill(.quaternary).aspectRatio(2 / 3, contentMode: .fit)
            .overlay { Image(systemName: "magnifyingglass") }
        }
      }.frame(width: 104, height: 156, alignment: .bottom)
      Text((entry.number.map { "\($0). " } ?? "") + entry.title).font(.caption).lineLimit(2, reservesSpace: true)
        .foregroundStyle(.primary).multilineTextAlignment(.leading)
      if entry.item != nil { Label("In Library", systemImage: "checkmark.circle.fill").font(.caption2) }
    }.frame(width: 104)
    if let item = entry.item {
      NavigationLink { OwnedDetail(item: item) } label: { label }.buttonStyle(.plain)
    } else if let book = entry.book {
      NavigationLink { DetailView(book: book) } label: { label }.buttonStyle(.plain)
    } else {
      Button { model.router.search(entry.title) } label: { label }.buttonStyle(.plain)
    }
  }

  private var list: some View {
    let all = sections()
    let codes = Set(all.flatMap { $0.1.flatMap(\.languages) }).union(["", "de", "en", language])
    let visible = all.map { ($0.0, $0.1.filter { language.isEmpty || $0.languages.contains(language) }) }
    return List {
      Picker("Language", selection: $language) {
        ForEach(["", "de", "en"] + codes.subtracting(["", "de", "en"]).sorted(), id: \.self) { code in
          Text(code.isEmpty ? "All" : Locale(identifier: "en").localizedString(forLanguageCode: code) ?? code).tag(code)
        }
      }
      if !language.isEmpty { Text("Only known matches are shown. Open Library languages refer to available editions.").font(.caption) }
      if case .series(let kind) = mode {
        Group {
          switch kind {
          case .manga:
            Text("AniList · Direct relationships. Titles within each group are alphabetical.")
          case .comic:
            Text("Wikidata · Numbered issues only. Crossover events may be incomplete.")
          default:
            Text("Wikidata · Series order applies to the works. Search the catalog to check edition availability.")
          }
        }.font(.footnote).foregroundStyle(.secondary)
      }
      if loading { ProgressView() }
      if failed { Text("Some results are unavailable.").foregroundStyle(.secondary) }
      if !loading && visible.allSatisfy({ $0.1.isEmpty }) { Text("No matching titles.") }
      ForEach(visible.indices, id: \.self) { i in
        let section = visible[i]
        if !section.1.isEmpty {
          Section(section.0) {
            ForEach(section.1.indices, id: \.self) { index in
              row(section.1[index])
            }
          }
        }
      }
    }
    .navigationTitle(heading)
    .task { if loading { await load() } }
    .refreshable { await load() }
  }

  private var heading: String {
    if case .similar = mode { return "More like this" }
    return query
  }

  @ViewBuilder private func row(_ entry: Entry) -> some View {
    let label = HStack {
      if let item = entry.item { item.artwork().frame(width: 44) }
      else if let book = entry.book { CatalogCover(book: book, source: "explore/" + book.id).frame(width: 44) }
      VStack(alignment: .leading, spacing: 4) {
        Text((entry.number.map { "\($0). " } ?? "") + entry.title).font(.headline)
        if entry.item == nil && entry.book == nil { Label("Search catalog", systemImage: "magnifyingglass").font(.caption) }
        if !entry.author.isEmpty { Text(entry.author).font(.subheadline).foregroundStyle(.secondary) }
        if entry.item != nil { Label("In Library", systemImage: "checkmark.circle.fill").font(.caption).foregroundStyle(.tint) }
      }
    }
    if let item = entry.item {
      NavigationLink { OwnedDetail(item: item) } label: { label }
    } else if let book = entry.book {
      NavigationLink { DetailView(book: book) } label: { label }
    } else {
      Button { model.router.search(entry.title) } label: { label }
    }
  }

  private func loadOrder() async {
    guard case .series(let kind) = mode else { return }
    do { groups = try await ReadingOrder.shared.groups(for: query, kind: kind) }
    catch { failed = true }
  }

  private func load() async {
    guard !model.offline else { loading = false; return }
    failed = false
    books = seed.map { [$0] } ?? []
    let catalog = model.catalog, client = model.client
    async let order: Void = loadOrder()
    await withTaskGroup(of: Result<[Book], Error>.self) { tasks in
      for kind in kinds {
        tasks.addTask {
          do { return .success(try await catalog.search(query, kind: kind, client: client)) }
          catch { return .failure(error) }
        }
      }
      // Manga search is title-based. Include matching credits from the existing discovery shelves.
      if case .author = mode {
        tasks.addTask {
          do { return .success(try await catalog.groups(.manga, client: client).flatMap(\.items)) }
          catch { return .failure(error) }
        }
      }
      if case .similar(let kind, _, let writer) = mode {
        tasks.addTask {
          do {
            let shelves = try await catalog.groups(kind, client: client)
            let related = shelves.flatMap(\.items).filter { book in
              book.subjects.contains(query) || (!writer.isEmpty && book.author == writer)
            }
            return .success(related)
          } catch { return .failure(error) }
        }
      }
      for await result in tasks {
        guard !Task.isCancelled else { return }
        switch result {
        case .success(let hits):
          if case .author = mode {
            books += catalogUnique(hits).filter { matches($0.title, $0.author, [:]) }
          } else {
            books += catalogUnique(hits)
          }
        case .failure(let error): failed = true; _ = model.expired(error)
        }
      }
    }
    if !Task.isCancelled, books.contains(where: { $0.id.hasPrefix("/works/") }) {
      // Similarity queries may be subjects. Only pass a creator name in that case.
      var name = query
      if case .similar(_, _, let author) = mode { name = names(author).first ?? "" }
      editions = (try? await ReadingOrder.shared.editionLanguages(for: name)) ?? [:]
    }
    await order
    if !Task.isCancelled { loading = false }
  }
}
