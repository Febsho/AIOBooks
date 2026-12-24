import AIOBooksKit
import SwiftUI

func libraryTime(_ seconds: Double) -> String {
  let t = Int(min(1e10, max(0, seconds.isFinite ? seconds : 0)))
  return (t >= 3600 ? "\(t/3600):" : "") + String(format: "%02d:%02d", t / 60 % 60, t % 60)
}

extension LibraryItem {
  @MainActor func artwork(_ source: String? = nil, natural: Bool = false, illuminate: Bool = false, pixelLimit: Int = 800, fixedRatio: CGFloat? = nil) -> CoverView {
    CoverView(path: cover, title: title, author: author, kind: kind, source: source, natural: natural, illuminate: illuminate, pixelLimit: pixelLimit, fixedRatio: fixedRatio)
  }
  var medium: String {
    CatalogKinds.singular(kind)
  }
}

struct LibraryView: View {
  @Environment(\.accent) private var accent
  @Environment(Theme.self) private var theme
  @Environment(AppModel.self) private var model
  @Environment(\.dynamicTypeSize) private var type
  @Environment(\.displayScale) private var scale
  @State private var viewport = CGSize.zero
  @State private var positionInList = ScrollPosition()
  @State private var query = ""
  @State private var filter = "All"
  @State private var selectedBookmarks: LibraryItem?
  @State private var newCollectionItem: LibraryItem?
  @State private var collectionName = ""
  @State private var facet = ""
  @State private var details: LibraryItem?
  @State private var deleting: LibraryItem?
  @State private var busy = false
  @ScaledMetric private var width = 145.0
  init(kind: BookKind? = nil) {
    _filter = State(initialValue: kind.map(CatalogKinds.plural) ?? "All")
  }
  private let services = ["AniList", "Hardcover"]
  private var settings: LibraryPreferences {
    model.settings.values.get("library") ?? LibraryPreferences()
  }
  private let sorts = [("Recently opened", "recent"), ("Recently added", "added"), ("Title", "title"), ("Author", "author"), ("Progress", "progress")]
  private let grouping = [("None", ""), ("Author", "author"), ("Series", "series"), ("Genre", "genres")]

  private func preference(_ path: WritableKeyPath<LibraryPreferences, String>) -> Binding<String> {
    Binding(get: { settings[keyPath: path] }, set: { value in
      var next = settings
      next[keyPath: path] = value
      model.settings.set(next, for: "library", model: model)
    })
  }

  private func groups(_ book: LibraryItem) -> [String] {
    let group = settings.view == "shelves" && settings.group.isEmpty ? "series" : settings.group
    let raw = switch group {
    case "author": book.author
    case "series": book.facets["series"]?.replacingOccurrences(
      of: #"(?i)[, ]+(?:#\s*|(?:book|vol\.?|volume|part)\s+)\d+(?:\.\d+)?\b"#,
      with: "", options: .regularExpression) ?? AppModel.seriesInfo(book)?.name.capitalized ?? ""
    case "genres": book.facets["genres"] ?? ""
    default: ""
    }
    return raw.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
  }
  private func position(_ b: LibraryItem) -> Position? {
    guard let p = model.positions[b.id], p.reset != true else { return nil }
    return p
  }
  private func detail(_ b: LibraryItem) -> String {
    if model.saved.isSetAside(b, at: position(b)) { return "✓ Finished" }
    guard let p = position(b) else { return "" }
    if b.kind == .audio { return libraryTime(p.value ?? 0) }
    if let v = p.value { return "Page \((v+1).formatted(.number.precision(.fractionLength(0))))" }
    return p.done.formatted(.percent.precision(.fractionLength(0)))
  }
  var body: some View {
    let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
    let matches = model.library.filter { b in
      (!model.offline || model.local(b.id) != nil) && (filter == "All" || (filter == "Downloaded" && model.local(b.id) != nil) || CatalogKinds.plural(b.kind) == filter)
        && (q.isEmpty
          || [b.title, b.author, b.folder].joined(separator: " ").localizedCaseInsensitiveContains(
            q))
    }
    let facets = Set(matches.flatMap(groups)).sorted()
    let books = matches.filter { !facets.contains(facet) || groups($0).contains(facet) }.sorted {
      a, b in
      switch settings.sort {
      case "added" where a.added != b.added: return a.added > b.added
      case "author" where a.author != b.author:
        return a.author.localizedStandardCompare(b.author) == .orderedAscending
      case "progress" where (position(a)?.done ?? 0) != (position(b)?.done ?? 0):
        return (position(a)?.done ?? 0) > (position(b)?.done ?? 0)
      case "recent" where (position(a)?.at ?? 0) != (position(b)?.at ?? 0):
        return (position(a)?.at ?? 0) > (position(b)?.at ?? 0)
      default:
        let order = a.title.localizedStandardCompare(b.title)
        return order == .orderedSame ? a.id < b.id : order == .orderedAscending
      }
    }
    Group {
      if services.contains(filter) {
        // Each service owns its own results, lookup task and refresh lifecycle.
        VStack(spacing: 0) {
          chips
          TrackerListView(service: filter.lowercased(), query: query).id(filter)
        }
      } else {
        results(books, facets: facets, query: q)
      }
    }
      .onGeometryChange(for: CGSize.self, of: { $0.size }) { viewport = $0 }
      .onChange(of: facets) { if !facets.contains(facet) { facet = "" } }
      // Behind the whole page: on the list alone it spills over the title and chips.
      .livingCanvas(paused: deleting != nil)
      .onChange(of: model.router.libraryVisit) {
        filter = model.router.libraryKind.map(CatalogKinds.plural) ?? "All"
        query = ""
        facet = ""
        model.category = booksKind(filter) ?? .audio
        positionInList.scrollTo(edge: .top)
      }
      .searchable(text: $query, prompt: "Find a title or author")
      .onChange(of: model.tracking.accounts) {
        if services.contains(filter), model.tracking.accounts[filter.lowercased()] == nil {
          filter = "All"
        }
      }
      .navigationDestination(isPresented: Binding(get: { details != nil }, set: { if !$0 { details = nil } })) {
        if let details { OwnedDetail(item: details) }
      }
      .sheet(item: $selectedBookmarks) { TitleBookmarksView(item: $0) }
      .alert("New collection", isPresented: Binding(get: { newCollectionItem != nil }, set: { if !$0 { newCollectionItem = nil } }),
             presenting: newCollectionItem) { item in
        TextField("Name", text: $collectionName)
        Button("Create") {
          let name = collectionName.trimmingCharacters(in: .whitespacesAndNewlines)
          if !name.isEmpty {
            model.saveCollection(BookCollection(name: String(name.prefix(200)), items: [item.id], created: ProfileSettings.now))
          }
        }
        Button("Cancel", role: .cancel) {}
      }
      .navigationTitle("My Library").navigationSubtitle(model.offline ? "Offline" : "")
      .onAppear { model.category = booksKind(filter) ?? .audio }
      .alert(
        "Delete “\(deleting?.title ?? "")”?",
        isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
        presenting: deleting
      ) { b in
        Button("Delete", role: .destructive) { change(b, delete: true) }
        Button("Cancel", role: .cancel) {}
      } message: { _ in
        Text(
          "Its files are removed from the server and from Audiobookshelf. This cannot be undone.")
      }
  }
  private func results(_ books: [LibraryItem], facets: [String], query q: String) -> some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 16) {
        chips.padding(.horizontal, -16)
        let controls = type >= .xxLarge
          ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
        controls {
          Text("\(books.count) " + (books.count == 1 ? "title" : "titles"))
            .foregroundStyle(.secondary)
          if type < .xxLarge { Spacer(minLength: 0) }
          HStack(spacing: 8) {
            Picker("View", selection: preference(\.view)) {
              Label("Grid", systemImage: "square.grid.2x2").tag("grid")
              Label("List", systemImage: "list.bullet").tag("list")
              Label("Shelves", systemImage: "books.vertical").tag("shelves")
            }.pickerStyle(.segmented).labelStyle(.iconOnly).fixedSize()
            Menu {
              Picker("Sort", selection: preference(\.sort)) {
                ForEach(sorts, id: \.1) { Text($0.0).tag($0.1) }
              }
              Section("Group") {
                Picker("Group", selection: preference(\.group)) {
                  ForEach(grouping, id: \.1) { Text($0.0).tag($0.1) }
                }
                if !facets.isEmpty {
                  Picker("Show only", selection: $facet) {
                    Text("All groups").tag("")
                    ForEach(facets, id: \.self) { Text($0) }
                  }.pickerStyle(.menu)
                }
              }
            } label: {
              Label("Sort and group", systemImage: "arrow.up.arrow.down").labelStyle(.iconOnly)
                .frame(width: 24, height: 24)
            }.buttonStyle(.glass).buttonBorderShape(.circle)
          }
        }
        if (model.loadingLibrary && model.library.isEmpty) || busy {
          if busy { LoadingView() }
          else { CatalogShelfPlaceholder().accessibilityLabel("Loading library") }
        } else if let error = model.libraryError, model.library.isEmpty {
          ErrorView(message: error) { Task { await model.refreshLibrary() } }
        } else {
          if q.isEmpty, settings.sort == "recent",
            let b = books.first(where: { position($0) != nil && !model.saved.isSetAside($0, at: position($0)) })
          {
            ribbon(b)
          }
          if filter == "All", q.isEmpty {
            CollectionsRail()
            SavedBookShelf(title: "Wishlist", books: model.saved.state?.wishlist ?? [],
                           source: "library/wishlist", tileWidth: 104)
          }
          if books.isEmpty {
            ContentUnavailableView {
              Label(model.offline ? "No matching downloads" : model.library.isEmpty ? "Your library is empty" : "No matching titles",
                    systemImage: "books.vertical")
            } actions: {
              Button(model.library.isEmpty && !model.offline ? "Browse Discovery" : "Clear filters") {
                if model.library.isEmpty && !model.offline { model.router.tab = .discovery }
                else { query = ""; filter = "All"; facet = "" }
              }.buttonStyle(.glass)
            }
          }
          libraryResults(books)
        }
      }.padding().frame(maxWidth: 1120, alignment: .leading).frame(maxWidth: .infinity)
    }
    .scrollPosition($positionInList)
    .onChange(of: filter) { positionInList.scrollTo(edge: .top) }
    .refreshable { await model.refreshLibrary() }
  }
  private func ribbon(_ b: LibraryItem) -> some View {
    Button {
      model.open(b, source: "resume/" + b.id)
    } label: {
      HStack {
        b.artwork("resume/" + b.id, illuminate: true, pixelLimit: 360).frame(width: 68)
        VStack(alignment: .leading) {
          Text(b.kind == .audio ? "Continue listening" : "Continue reading").font(.caption.bold())
            .foregroundStyle(.tint)
          Text(b.title).font(.headline)
          Text((b.files.count > 1 ? "Part \((position(b)?.file ?? 0)+1) · " : "") + detail(b)).font(
            .caption)
        }
        Spacer()
        Image(systemName: b.kind == .audio ? "play.fill" : "arrow.right")
      }.padding(16).glassEffect(.regular.interactive(), in: .rect(cornerRadius: 20))
    }.buttonStyle(.plain)
  }
  private var chips: some View {
    let names: [String] =
      ["All", "Downloaded"] + CatalogKinds.all.map(CatalogKinds.plural)
      + services.filter { model.tracking.accounts[$0.lowercased()] != nil }
    return ScrollView(.horizontal) {
      HStack {
        ForEach(names, id: \.self) { name in
          Button(name) {
            filter = name
            model.category = booksKind(name) ?? .audio
          }
          .buttonStyle(.bordered).buttonBorderShape(.capsule).tint(
            filter == name ? accent : Color.secondary
          )
          .accessibilityAddTraits(filter == name ? .isSelected : [])
        }
      }.padding(.horizontal)
    }.scrollIndicators(.hidden).fixedSize(horizontal: false, vertical: true)
  }
  private func booksKind(_ name: String) -> BookKind? {
    CatalogKinds.all.first { CatalogKinds.plural($0) == name }
  }
  @ViewBuilder private func libraryResults(_ books: [LibraryItem]) -> some View {
    if settings.view == "shelves" {
      let shelves = Dictionary(grouping: books) { groups($0).first ?? "Other titles" }
      ForEach(shelves.keys.sorted(), id: \.self) { name in
        let shelf = shelves[name] ?? []
        VStack(alignment: .leading, spacing: 10) {
          Label(name, systemImage: shelf.count > 1 ? "rectangle.stack.fill" : "book.closed.fill")
            .font(.shelfHeading).accessibilityAddTraits(.isHeader)
          ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: 14) {
              ForEach(shelf, id: \.id) { book in
                card(book, source: "library/shelf/" + name + "/" + book.id, stacked: shelf.count > 1 && shelf.first?.id == book.id)
                  .frame(width: 132)
              }
            }
          }.scrollIndicators(.hidden)
        }
      }
    } else if settings.view == "list" {
      LazyVStack(alignment: .leading) {
        ForEach(books, id: \.id) { card($0, source: "library/list/" + $0.id, list: true) }
      }
    } else {
      LazyVGrid(columns: [GridItem(.adaptive(minimum: min(width * theme.prefs.coverScale, 260)),
                                         spacing: 16, alignment: .top)], spacing: 22) {
        ForEach(books, id: \.id) { card($0, source: "library/grid/" + $0.id) }
      }
    }
  }

  private func card(_ book: LibraryItem, source: String, list: Bool = false, stacked: Bool = false) -> some View {
    let layout = list ? AnyLayout(HStackLayout(alignment: .center, spacing: 12))
      : AnyLayout(VStackLayout(alignment: .leading, spacing: 5))
    return Button {
      model.open(book, source: source)
    } label: {
      layout {
        Color.clear.aspectRatio(0.71, contentMode: .fit)
          .overlay {
            book.artwork(source, pixelLimit: list ? 240 : 560, fixedRatio: 0.71)
              .frame(maxWidth: .infinity, maxHeight: .infinity)
          }.clipped()
          .background {
            if stacked {
              RoundedRectangle(cornerRadius: 8).fill(.white.opacity(0.17)).offset(x: 5, y: 3)
            }
          }
          .overlay(alignment: .bottom) {
            if let progress = position(book)?.done {
              ProgressView(value: min(1, max(0, progress))).padding(5).background(.black.opacity(0.67))
                .accessibilityLabel("Progress")
            }
          }
          .overlay(alignment: .topTrailing) {
            if model.local(book.id) != nil {
              Image(systemName: "arrow.down.circle.fill").symbolRenderingMode(.palette)
                .foregroundStyle(.white, .black.opacity(0.75)).padding(5).accessibilityLabel("Downloaded")
            }
          }.frame(width: list ? 55 : nil)
        VStack(alignment: .leading, spacing: 4) {
          Text(book.title).font(.headline).lineLimit(2, reservesSpace: true)
          Text(book.author.isEmpty ? "Unknown author" : book.author).foregroundStyle(.secondary)
            .lineLimit(1).truncationMode(.tail)
          Text([book.medium, detail(book)].filter { !$0.isEmpty }.joined(separator: " · "))
            .foregroundStyle(.tint).lineLimit(1)
          if let fraction = model.fractions[book.id] {
            ProgressView(value: fraction).accessibilityLabel("Downloading")
          }
        }.frame(maxWidth: .infinity, alignment: .leading)
      }.font(.caption).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
    }.buttonStyle(.plain).contextMenu { actions(book) }
  }
  private func downloadOptions(_ item: LibraryItem) -> ReaderOptions {
    let paper = LibraryPaper.saved(for: item.kind, account: model.accountID, itemID: item.id)
    let reflows = item.files.contains { file in
      ["epub", "mobi", "fb2"].contains(file.ext.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".")))
    }
    return paper.options(bounds: viewport, scale: scale, textLayout: reflows)
  }

  @ViewBuilder private func actions(_ b: LibraryItem) -> some View {
    Button(b.kind == .audio ? "Play" : "Open", systemImage: b.kind == .audio ? "play" : "book") {
      model.open(b)
    }
    Button("View details", systemImage: "info.circle") { details = b }
    DownloadActions(item: b, options: downloadOptions(b))
    Button("Edit metadata", systemImage: "pencil") { model.router.push(.editor(b.id)) }
    FinishTitleButton(item: b)
    Button("Bookmarks", systemImage: "bookmark") { selectedBookmarks = b }
    Menu("Collections", systemImage: "rectangle.stack") {
      ForEach(model.settings.values.collections) { collection in
        let included = collection.items.contains(b.id)
        Button(collection.name, systemImage: included ? "checkmark" : "plus") {
          var updated = collection
          if included { updated.items.removeAll { $0 == b.id } }
          else { updated.items.append(b.id) }
          model.saveCollection(updated)
        }
      }
      Button("New collection", systemImage: "plus") { collectionName = ""; newCollectionItem = b }
    }
    if position(b) != nil {
      Button("Reset progress", systemImage: "arrow.counterclockwise") { change(b) }
    }
    Button("Delete from library", systemImage: "trash", role: .destructive) { deleting = b }
  }
  private func change(_ b: LibraryItem, delete: Bool = false) {
    guard !busy else { return }
    busy = true
    Task {
      defer { busy = false }
      do {
        if delete { _ = try await model.client.deleteLibraryItem(id: b.id) }
        if model.playback.current?.id == b.id { model.playback.stop(save: false) }
        if model.playback.reading?.id == b.id { model.playback.reading = nil }
        await model.playback.pendingSave?.value
        guard model.active else { return }
        model.tracking.cancelPending(for: b.id)
        if delete {
          model.removeDownload(b.id)
          model.library.removeAll { $0.id == b.id }
          try model.downloads.update(model.library)
          await model.refreshLibrary()
        }
        try await model.progress.reset(itemID: b.id)
        await model.refreshPositions()
        await model.playback.flush()
      } catch { model.report(error) }
    }
  }
}

