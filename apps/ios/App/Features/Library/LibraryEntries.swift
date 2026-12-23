import AIOBooksKit
import SwiftUI

func libraryTime(_ seconds: Double) -> String {
  let t = Int(min(1e10, max(0, seconds.isFinite ? seconds : 0)))
  return (t >= 3600 ? "\(t/3600):" : "") + String(format: "%02d:%02d", t / 60 % 60, t % 60)
}

extension LibraryItem {
  @MainActor func artwork(_ source: String? = nil, natural: Bool = false, illuminate: Bool = false, pixelLimit: Int = 800) -> CoverView {
    CoverView(path: cover, title: title, author: author, kind: kind, source: source, natural: natural, illuminate: illuminate, pixelLimit: pixelLimit)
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
  @State private var sort = "Recently opened"
  @State private var facet = ""
  @State private var details: LibraryItem?
  @State private var deleting: LibraryItem?
  @State private var busy = false
  @ScaledMetric private var width = 145.0
  init(kind: BookKind? = nil) {
    _filter = State(initialValue: kind.map(CatalogKinds.plural) ?? "All")
  }
  private let services = ["AniList", "Hardcover"]
  private func groups(_ b: LibraryItem) -> [String] {
    let raw =
      sort == "Author"
      ? b.author : b.facets[sort == "Genre" ? "genres" : sort == "Series" ? "series" : ""] ?? ""
    return raw.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter {
      !$0.isEmpty
    }
  }
  private func position(_ b: LibraryItem) -> Position? {
    guard let p = model.positions[b.id], p.reset != true else { return nil }
    return p
  }
  private func detail(_ b: LibraryItem) -> String {
    guard let p = position(b) else { return "" }
    if p.done >= ActivityHistory.finishedThreshold { return "✓ Finished" }
    if b.kind == .audio { return libraryTime(p.value ?? 0) }
    if let v = p.value { return "Page \((v+1).formatted(.number.precision(.fractionLength(0))))" }
    return p.done.formatted(.percent.precision(.fractionLength(0)))
  }
  var body: some View {
    let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
    let matches = model.library.filter { b in
      (filter == "All" || (filter == "Downloaded" && model.local(b.id) != nil) || CatalogKinds.plural(b.kind) == filter)
        && (q.isEmpty
          || [b.title, b.author, b.folder].joined(separator: " ").localizedCaseInsensitiveContains(
            q))
    }
    let facets = Set(matches.flatMap(groups)).sorted()
    let books = matches.filter { !facets.contains(facet) || groups($0).contains(facet) }.sorted {
      a, b in
      if sort == "Recently opened" { return (position(a)?.at ?? 0) > (position(b)?.at ?? 0) }
      let order = (groups(a).first ?? "").localizedStandardCompare(groups(b).first ?? "")
      return order == .orderedSame
        ? a.title.localizedStandardCompare(b.title) == .orderedAscending
        : order == .orderedAscending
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
        sort = "Recently opened"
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
          Picker("Group library", selection: $sort) {
            ForEach(["Recently opened", "Title A–Z", "Author", "Series", "Genre"], id: \.self) {
              Text($0)
            }
          }
          if !facets.isEmpty {
            Picker("All groups", selection: $facet) {
              Text("All groups").tag("")
              ForEach(facets, id: \.self) { Text($0) }
            }
          }
        }.pickerStyle(.menu)
        if (model.loadingLibrary && model.library.isEmpty) || busy {
          if busy { LoadingView() }
          else { CatalogShelfPlaceholder().accessibilityLabel("Loading library") }
        } else if let error = model.libraryError, model.library.isEmpty {
          ErrorView(message: error) { Task { await model.refreshLibrary() } }
        } else {
          if q.isEmpty, sort == "Recently opened",
            let b = books.first(where: { (position($0)?.done ?? 1) < ActivityHistory.finishedThreshold })
          {
            ribbon(b)
          }
          if filter == "All", q.isEmpty {
            SavedBookShelf(title: "Wishlist", books: model.saved.state?.wishlist ?? [],
                           source: "library/wishlist", tileWidth: 104)
          }
          if books.isEmpty {
            ContentUnavailableView {
              Label(model.library.isEmpty ? "Your library is empty" : "No matching titles", systemImage: "books.vertical")
            } actions: {
              Button(model.library.isEmpty ? "Browse Discovery" : "Show all titles") {
                if model.library.isEmpty { model.router.tab = .discovery }
                else { query = ""; filter = "All"; facet = "" }
              }.buttonStyle(.glass)
            }
          }
          LazyVGrid(
            columns: [GridItem(.adaptive(minimum: min(width * theme.prefs.coverScale, 260)), spacing: 16, alignment: .top)],
            spacing: 22
          ) {
            ForEach(books, id: \.id) { b in card(b, illuminate: b.id == books.first?.id) }
          }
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
  private func card(_ b: LibraryItem, illuminate: Bool) -> some View {
    Button {
      model.open(b, source: "library/" + b.id)
    } label: {
      VStack(alignment: .leading, spacing: 5) {
        b.artwork("library/" + b.id, illuminate: illuminate)
          .overlay(alignment: .bottomTrailing) {
            if model.local(b.id) != nil {
              Image(systemName: "arrow.down.circle.fill").symbolRenderingMode(.palette)
                .foregroundStyle(.white, .black.opacity(0.7)).padding(6).accessibilityLabel("Downloaded")
            }
          }
        if let fraction = model.fractions[b.id] {
          ProgressView(value: fraction).accessibilityLabel("Downloading")
        }
        if let message = model.downloadErrors[b.id] { Text(message).foregroundStyle(.secondary) }
        Text(b.title).font(.headline).lineLimit(type.isAccessibilitySize ? nil : 4)
          .fixedSize(horizontal: false, vertical: true)
        Text(groups(b).first ?? (b.author.isEmpty ? "Unknown author" : b.author)).foregroundStyle(
          .secondary
        ).lineLimit(2)
        Text([b.medium, detail(b)].filter { !$0.isEmpty }.joined(separator: " · ")).foregroundStyle(
          .tint)
      }.font(.caption)
    }.buttonStyle(.plain).contextMenu { actions(b) }
      .overlay(alignment: .topTrailing) {
        Menu {
          actions(b)
        } label: {
          Image(systemName: "ellipsis").frame(width: 36, height: 36)
            .foregroundStyle(.white).background(.black.opacity(0.54), in: Circle())
            .frame(width: 44, height: 44).contentShape(Rectangle())
        }.accessibilityLabel("Options for " + b.title).padding(5)
      }
      .rise(lazyCell: true)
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
    if (position(b)?.done ?? 0) < SavedState.finishedThreshold {
      Button("Mark as finished", systemImage: "checkmark") { change(b, finish: true) }
    }
    if position(b) != nil {
      Button("Reset progress", systemImage: "arrow.counterclockwise") { change(b) }
    }
    Button("Delete from library", systemImage: "trash", role: .destructive) { deleting = b }
  }
  private func change(_ b: LibraryItem, finish: Bool = false, delete: Bool = false) {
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
        if finish {
          await model.playback.write(
            b, Position(done: 1, file: max(0, b.files.count - 1), fileDone: true, value: 0))
        } else {
          try await model.progress.reset(itemID: b.id)
          await model.refreshPositions()
        }
        await model.playback.flush()
      } catch { model.report(error) }
    }
  }
}

