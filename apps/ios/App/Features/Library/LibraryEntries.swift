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
  @Environment(Theme.self) private var theme
  @Environment(AppModel.self) private var model
  @Environment(\.dynamicTypeSize) private var type
  @Environment(\.displayScale) private var scale
  @State private var viewport = CGSize.zero
  @State private var positionInList = ScrollPosition()
  @State private var query = ""
  @State private var filter = "All"
  @State private var actions = LibraryActionState()
  @State private var facet = ""
  @State private var arranging = false
  private var layout: AdaptiveLayout { AdaptiveLayout(size: viewport) }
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
    let terms = q.split(whereSeparator: { $0.isWhitespace }).map(String.init)
    let folderTiles = model.mangaSeries.compactMap { folder -> LibraryItem? in
      let chapters = model.seriesChapters(folder)
      guard filter == "All" || filter == "Downloaded"
        || chapters.contains(where: { CatalogKinds.plural($0.kind) == filter }) else { return nil }
      if (model.offline || filter == "Downloaded") && !chapters.contains(where: { model.local($0.id) != nil }) { return nil }
      if !terms.isEmpty {
        let series = folder.title + " " + folder.author
        let remaining = terms.filter { !series.localizedStandardContains($0) }
        guard remaining.isEmpty || chapters.contains(where: { chapter in
          remaining.allSatisfy { chapter.title.localizedStandardContains($0) }
        }) else { return nil }
      }
      return folder.tile(added: chapters.map(\.added).max() ?? 0)
    }
    let matches = model.titles.filter { b in
      model.chapterFolders[b.id] == nil &&
      (!model.offline || model.local(b.id) != nil) && (filter == "All" || (filter == "Downloaded" && model.local(b.id) != nil) || CatalogKinds.plural(b.kind) == filter)
        && terms.allSatisfy { b.title.localizedStandardContains($0)
          || b.author.localizedStandardContains($0) || b.folder.localizedStandardContains($0) }
    } + folderTiles
    let facets = Set(matches.flatMap(groups)).sorted()
    let books = matches.filter { !facets.contains(facet) || groups($0).contains(facet) }.sorted {
      a, b in
      switch settings.sort {
      case "added" where a.addedAt != b.addedAt: return a.addedAt > b.addedAt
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
      .livingCanvas(paused: actions.deleting != nil)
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
      .libraryActions(actions)
      .sheet(isPresented: $arranging) { LibraryPartsEditor(value: libraryParts) }
      .navigationTitle("My Library").navigationSubtitle(model.offline ? "Offline" : "")
      .onAppear { model.category = booksKind(filter) ?? .audio }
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
              Button("Arrange sections", systemImage: "rectangle.3.group") { arranging = true }
            } label: {
              Label("Sort and group", systemImage: "arrow.up.arrow.down").labelStyle(.iconOnly)
                .frame(width: 24, height: 24)
            }.buttonStyle(.glass).buttonBorderShape(.circle)
          }
        }
        if (model.loadingLibrary && model.library.isEmpty) || actions.busy {
          if actions.busy { LoadingView() }
          else { CatalogShelfPlaceholder().accessibilityLabel("Loading library") }
        } else if let error = model.libraryError, model.library.isEmpty {
          ErrorView(message: error) { Task { await model.refreshLibrary() } }
        } else {
          let resume = q.isEmpty && settings.sort == "recent" ? books.compactMap { book -> LibraryItem? in
            if let folder = model.mangaSeries.first(where: { $0.id == book.id }) {
              let chapters = model.seriesChapters(folder, availableOnly: model.offline || filter == "Downloaded")
              return model.continuation(in: folder, chapters: chapters)
            }
            return book
          }.first(where: { position($0) != nil && !model.saved.isSetAside($0, at: position($0)) }) : nil
          let wide = layout.isWide && !type.isAccessibilitySize
          let parts = libraryParts
          let everything = filter == "All" && q.isEmpty
          ForEach(parts.ordered.filter(parts.shows), id: \.self) { part in
            switch part {
            case "resume":
              if let resume { ribbon(resume).frame(maxWidth: wide ? 420 : .infinity, alignment: .leading) }
            case "collections":
              if everything { CollectionsRail() }
            case "wishlist":
              if everything {
                SavedBookShelf(title: "Wishlist", books: model.saved.state?.wishlist ?? [],
                               source: "library/wishlist", list: .wishlist, showsOwnership: true)
              }
            default:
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
          }
        }
      }.padding().frame(maxWidth: 1120, alignment: .leading).frame(maxWidth: .infinity)
    }
    .scrollPosition($positionInList)
    .onChange(of: filter) { positionInList.scrollTo(edge: .top) }
    .refreshable { await model.refreshLibrary() }
  }
  private var libraryParts: LibraryParts {
    model.settings.values.get("libraryParts") ?? LibraryParts()
  }

  private func ribbon(_ b: LibraryItem) -> some View {
    Button {
      model.open(b, source: "resume/" + b.id)
    } label: {
      HStack {
        b.artwork("resume/" + b.id, illuminate: true, pixelLimit: 360, fixedRatio: 2 / 3).frame(width: 62)
        VStack(alignment: .leading, spacing: 3) {
          Text(b.kind == .audio ? "Continue listening" : "Continue reading").font(.caption.bold())
            .foregroundStyle(.tint)
          Text(b.title).font(.headline).lineLimit(2).multilineTextAlignment(.leading)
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
          ChipButton(title: name, selected: filter == name) {
            filter = name
            model.category = booksKind(name) ?? .audio
          }
        }
      }.padding(.horizontal).padding(.vertical, 4)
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
          ShelfHeading(name, note: shelf.count > 1 ? String(shelf.count) : "") {
            model.router.push(.titles(TitleList(title: name, source: .library(shelf))))
          }
          ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: 14) {
              ForEach(shelf, id: \.id) { book in
                card(book, source: "library/shelf/" + name + "/" + book.id, stacked: shelf.count > 1 && shelf.first?.id == book.id)
                  .frame(width: layout.coverWidth(132)).fixedSize(horizontal: false, vertical: true)
              }
            }
          }.scrollIndicators(.hidden).scrollClipDisabled()
        }
      }
    } else if settings.view == "list" {
      if layout.isWide && !type.isAccessibilitySize {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 20, alignment: .leading)], spacing: 16) {
          ForEach(books) { card($0, source: "library/list/" + $0.id, list: true) }
        }
      } else {
        LazyVStack(alignment: .leading) {
          ForEach(books) { card($0, source: "library/list/" + $0.id, list: true) }
        }.frame(maxWidth: AdaptiveLayout.readableWidth).frame(maxWidth: .infinity)
      }
    } else {
      LazyVGrid(columns: layout.coverColumns(width * theme.prefs.coverScale), spacing: 22) {
        ForEach(books, id: \.id) { card($0, source: "library/grid/" + $0.id) }
      }
    }
  }

  private func card(_ book: LibraryItem, source: String, list: Bool = false, stacked: Bool = false) -> some View {
    LibraryTile(item: book, source: source, list: list, stacked: stacked, state: actions, options: downloadOptions(book))
  }
  private func downloadOptions(_ item: LibraryItem) -> ReaderOptions {
    let paper = LibraryPaper.saved(for: item.kind, account: model.accountID, itemID: item.id)
    let reflows = item.files.contains { file in
      ["epub", "mobi", "fb2"].contains(file.ext.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".")))
    }
    return paper.options(bounds: viewport, scale: scale, textLayout: reflows)
  }
}

private struct LibraryPartsEditor: View {
  @State var value: LibraryParts
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  private let names = ["wishlist": "Wishlist", "collections": "Collections", "resume": "Continue reading",
                       "titles": "Your titles"]

  var body: some View {
    NavigationStack {
      List {
        ForEach(value.ordered, id: \.self) { section in
          Toggle(names[section] ?? section, isOn: Binding(
            get: { value.shows(section) },
            set: { shown in
              var hidden = (value.hidden ?? []).filter { $0 != section }
              if !shown { hidden.append(section) }
              value.hidden = hidden
            }
          )).disabled(section == "titles")
        }.onMove { offsets, target in
          var order = value.ordered
          order.move(fromOffsets: offsets, toOffset: target)
          value.order = order
        }
      }.environment(\.editMode, .constant(.active))
        .navigationTitle("Arrange library").navigationBarTitleDisplayMode(.inline)
        .toolbar {
          ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
          ToolbarItem(placement: .confirmationAction) {
            Button("Done") {
              value.order = value.ordered
              model.settings.set(value, for: "libraryParts", model: model)
              dismiss()
            }
          }
        }
    }.presentationDetents([.medium])
  }
}
