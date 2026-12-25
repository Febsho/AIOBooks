import AIOBooksKit
import SwiftUI

/// The full list behind the heading of a shelf.
struct TitleList: Hashable {
  enum Source {
    case recentlyAdded, continuing, upNext, downloads, wishlist, authorNews, finished
    case author(String), collection(UUID), library([LibraryItem])
    case books([Book]), entries([TitleEntry])
  }

  let id = UUID()
  let title: String
  let source: Source
  /// Set for a community question: every tile gets a button to vote.
  var prompt: CatalogPrompt? = nil
  var promptOffset = 0
  var votes: CatalogVotes? = nil
  var kind: BookKind? = nil

  static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
  func hash(into hasher: inout Hasher) { hasher.combine(id) }

  /// Titles of the library can be sorted by progress and filtered by status.
  var fromLibrary: Bool {
    switch source {
    case .recentlyAdded, .continuing, .upNext, .downloads, .author, .collection, .library: true
    default: false
    }
  }
}

/// One title of a list: in the library, in the catalog, in both or only known by name.
struct TitleEntry: Identifiable {
  var id: String
  var title: String
  var author = ""
  var kind: BookKind
  var number: Double? = nil
  var label = ""
  var book: Book? = nil
  var item: LibraryItem? = nil
  var current = false
  /// When it was added, finished or came out, for "Newest".
  var date = 0.0

  init(_ item: LibraryItem) {
    (id, title, author, kind) = ("item/" + item.id, item.title, item.author, item.kind)
    self.item = item
    date = Double(item.addedAt)
  }

  init(_ book: Book, id: String? = nil) {
    (self.id, title, author, kind) = (id ?? "book/" + book.id, book.title, book.author, book.kind)
    self.book = book
    date = Double(catalogText(book.year) ?? "") ?? 0
  }

  init(id: String, title: String, author: String = "", kind: BookKind) {
    (self.id, self.title, self.author, self.kind) = (id, title, author, kind)
  }
}

/// The heading of a shelf. It opens the full list.
struct ShelfHeading: View {
  let title: String
  var note = ""
  var action: (() -> Void)?

  init(_ title: String, note: String = "", action: (() -> Void)? = nil) {
    self.title = title
    self.note = note
    self.action = action
  }

  var body: some View {
    if let action {
      Button(action: action) {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
          Text(title).font(.shelfHeading).multilineTextAlignment(.leading)
          Image(systemName: "chevron.right").font(.subheadline.bold()).foregroundStyle(.secondary)
          Spacer(minLength: 8)
          if !note.isEmpty { Text(note).font(.bookCaption).foregroundStyle(.tint).lineLimit(1) }
        }.frame(minHeight: 44).contentShape(Rectangle())
      }.buttonStyle(.plain).accessibilityAddTraits(.isHeader).accessibilityHint("Opens the full list")
    } else {
      Text(title).font(.shelfHeading).accessibilityAddTraits(.isHeader)
    }
  }
}

extension AppModel {
  private func mark(_ item: LibraryItem) -> Position? {
    guard let mark = positions[item.id], mark.reset != true, mark.at != 0 else { return nil }
    return mark
  }

  var recentlyAdded: [LibraryItem] {
    grouped(titles.sorted { $0.addedAt == $1.addedAt ? $0.id < $1.id : $0.addedAt > $1.addedAt })
  }

  var continuing: [LibraryItem] {
    titles.filter { mark($0) != nil && !saved.isSetAside($0, at: mark($0)) }.sorted {
      let left = mark($0)?.at ?? 0, right = mark($1)?.at ?? 0
      return left == right ? $0.id < $1.id : left > right
    }
  }

  var upNext: [LibraryItem] {
    var seen = Set<String>()
    return (continuing + titles.filter(saved.isFinished)).compactMap(nextInSeries).filter { next in
      // A later chapter does not count while the one in between is still missing.
      if let chapter = next.chapter, let number = chapter.number.flatMap(Double.init),
         let reading = continuing.first(where: { $0.chapter?.id == chapter.id })?.chapter?.number.flatMap(Double.init),
         number >= reading.rounded(.down) + 2 { return false }
      return seen.insert(next.id).inserted
    }
  }

  var downloadedTitles: [LibraryItem] {
    downloads.titles.values.filter(\.complete).sorted { $0.created > $1.created }.map(\.item)
  }

  func titles(by author: String) -> [LibraryItem] {
    let key = SavedLibrary.normalized(author)
    return titles.filter { item in
      item.author.split(separator: ",").contains { SavedLibrary.normalized(String($0)) == key }
    }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
  }

  func status(_ item: LibraryItem) -> CollectionRule.Status {
    if saved.isSetAside(item, at: mark(item)) { return .finished }
    return mark(item) == nil ? .new : .started
  }

  /// The entry with the version in use now, for lists that were put together earlier.
  func present(_ entry: TitleEntry) -> TitleEntry {
    guard let item = entry.item else { return entry }
    var entry = entry
    entry.item = present(item)
    return entry
  }

  func entries(of list: TitleList) -> [TitleEntry] {
    switch list.source {
    case .recentlyAdded: return recentlyAdded.map { TitleEntry($0) }
    case .continuing: return continuing.map { TitleEntry($0) }
    case .upNext: return upNext.map { TitleEntry($0) }
    case .downloads: return downloadedTitles.map { TitleEntry($0) }
    case .author(let name): return grouped(titles(by: name)).map { TitleEntry($0) }
    case .collection(let id):
      guard let collection = settings.values.collections.first(where: { $0.id == id }) else { return [] }
      return items(in: collection).map { TitleEntry($0) }
    case .library(let items):
      var seen = Set<String>()
      return items.compactMap(present).filter { seen.insert($0.id).inserted }.map { TitleEntry($0) }
    case .wishlist: return catalogUnique(saved.state?.wishlist ?? []).map { TitleEntry($0) }
    case .authorNews: return catalogUnique(saved.followedNews).map { TitleEntry($0) }
    case .entries(let entries): return entries.map(present)
    case .finished:
      return saved.finishedThisYear().map { entry in
        var row = TitleEntry(id: "finished/" + entry.key, title: entry.title, author: entry.author, kind: entry.kind)
        row.item = ownershipIndex[entry.key]?.first { $0.kind == entry.kind }.map(current)
        row.date = Double(entry.at)
        return row
      }
    case .books(let books):
      if let prompt = list.prompt, let votes = list.votes {
        return catalogUnique(votes.ranked(prompt, in: books) + Array(books.dropFirst(list.promptOffset)) + books)
          .map { TitleEntry($0) }
      }
      // A list may name the same title twice.
      return books.enumerated().map { TitleEntry($1, id: "\($0)/" + $1.id) }
    }
  }
}

/// A tile for any entry, always with the same cover frame.
struct EntryTile: View {
  let entry: TitleEntry
  let source: String
  var rank: Int? = nil
  /// The frame of a mixed list. A list of audiobooks alone keeps its square covers.
  var portrait = true
  var state: LibraryActionState?
  @Environment(AppModel.self) private var model
  @Environment(\.accent) private var accent

  var body: some View {
    VStack(alignment: .leading, spacing: 5) {
      // The title of this page looks like its neighbours; it only does not open itself again.
      Group {
        if let book = entry.book {
          CatalogTile(book: book, source: source, rank: rank, shortTitle: true, showsOwnership: true, portrait: portrait)
        } else if let item = entry.item {
          LibraryTile(item: item, source: source, state: state)
        } else {
          Button { model.router.search(entry.title) } label: { named }
            .buttonStyle(.plain).accessibilityHint("Searches the catalog")
        }
      }.allowsHitTesting(!entry.current)
      if !caption.isEmpty { Text(caption).font(.caption2.weight(.semibold)).foregroundStyle(.secondary).lineLimit(2) }
    }
  }

  private var caption: String {
    let number = entry.number.map { "#" + $0.formatted(.number.precision(.fractionLength(0...2))) } ?? ""
    return [number, entry.label].filter { !$0.isEmpty }.joined(separator: " · ")
  }

  private var named: some View {
    VStack(alignment: .leading, spacing: 5) {
      Group {
        if let item = entry.item {
          LibraryCover(item: item, source: source)
        } else if let book = entry.book {
          CatalogCover(book: book, source: source, fixedRatio: portrait ? 2 / 3 : nil)
        } else {
          TileCover {
            CoverView(path: "", title: entry.title, author: entry.author, kind: entry.kind, fixedRatio: 2 / 3)
          }.overlay(alignment: .bottomTrailing) {
            Image(systemName: "magnifyingglass").font(.caption.bold()).foregroundStyle(.white)
              .padding(7).background(.black.opacity(0.6), in: .circle).padding(6)
          }
        }
      }
      Text(entry.title).font(.bookCaption).lineLimit(2, reservesSpace: true)
      Text(entry.author.isEmpty ? "Search catalog" : entry.author)
        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
    }
    .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
    .accessibilityElement(children: .combine)
  }
}

/// A shelf whose heading opens all of its titles.
struct EntryRail: View {
  let title: String
  let entries: [TitleEntry]
  let source: String
  @Environment(AppModel.self) private var model
  @State private var actions = LibraryActionState()
  @Environment(\.adaptiveLayout) private var layout
  @ScaledMetric(relativeTo: .body) private var width = 126.0

  var body: some View {
    CatalogRail(items: entries.prefix(60), title: title, total: entries.count, start: entries.first(where: \.current)?.id,
                viewAll: { model.router.push(.titles(TitleList(title: title, source: .entries(entries)))) }) { entry in
      EntryTile(entry: model.present(entry), source: source + "/" + entry.id, state: actions).frame(width: layout.coverWidth(width, maximum: 230))
    }.libraryActions(actions)
  }
}

struct TitleListView: View {
  let list: TitleList
  /// A collection can be renamed while its page is open.
  var name: String? = nil
  @Environment(AppModel.self) private var model
  @Environment(Theme.self) private var theme
  @State private var query = ""
  @State private var kind: BookKind?
  @State private var status: CollectionRule.Status?
  @State private var sort = Sort.standard
  @State private var actions = LibraryActionState()
  @Environment(\.adaptiveLayout) private var layout
  @ScaledMetric(relativeTo: .body) private var width = 128.0

  private enum Sort: String, CaseIterable {
    case standard = "Default", title = "Title", author = "Author", newest = "Newest", progress = "Progress"
  }

  var body: some View {
    let all = model.entries(of: list)
    let kinds = CatalogKinds.all.filter { kind in all.contains { $0.kind == kind } }
    let rows = shown(all)
    // Square covers only where every title has one.
    let portrait = kinds != [.audio] || all.contains { $0.book == nil }
    ScrollView {
      VStack(alignment: .leading, spacing: 16) {
        if kinds.count > 1 { kindChips(kinds) }
        HStack(spacing: 10) {
          Text("\(rows.count) " + (rows.count == 1 ? "title" : "titles"))
            .font(.subheadline).foregroundStyle(.secondary)
          Spacer(minLength: 0)
          if list.fromLibrary { statusMenu }
          sortMenu
        }
        if list.prompt != nil, let votes = list.votes { promptStatus(votes) }
        if case .finished = list.source {
          YearGoalButton { goal in
            Label(goal > 0 ? "Edit yearly goal" : "Set yearly goal", systemImage: "target")
          }.buttonStyle(.glass)
        }
        if rows.isEmpty {
          ContentUnavailableView {
            Label(all.isEmpty ? "No titles here yet" : "No matching titles",
                  systemImage: all.isEmpty ? "books.vertical" : "magnifyingglass")
          } actions: {
            if !all.isEmpty { Button("Clear filters") { query = ""; kind = nil; status = nil }.buttonStyle(.glass) }
          }
        } else {
          LazyVGrid(columns: layout.coverColumns(width * theme.prefs.coverScale), alignment: .leading, spacing: 22) {
            ForEach(rows) { entry in tile(entry, all: all, portrait: portrait) }
          }
        }
      }
      .padding(16).frame(maxWidth: 1120, alignment: .leading).frame(maxWidth: .infinity)
    }
    .livingCanvas()
    .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Find a title or author")
    .navigationTitle(name ?? list.title).navigationBarTitleDisplayMode(.inline)
    .libraryActions(actions)
  }

  private func tile(_ entry: TitleEntry, all: [TitleEntry], portrait: Bool) -> some View {
    let rank = list.title.hasPrefix("Top 10") ? all.firstIndex { $0.id == entry.id }.map { $0 + 1 } : nil
    return VStack(alignment: .leading, spacing: 8) {
      EntryTile(entry: entry, source: "list/\(list.id)/" + entry.id, rank: rank, portrait: portrait, state: actions)
      if let prompt = list.prompt, let votes = list.votes, let book = entry.book {
        let vote = votes.vote(for: book, prompt: prompt)
        let mine = vote?.mine == true
        Button((mine ? "✓ Your pick" : "Recommend") + (vote.map { " · \($0.count)" } ?? "")) {
          Task { await votes.save(book, prompt: prompt, kind: list.kind ?? book.kind, model: model) }
        }
        .font(.footnote.weight(.semibold)).buttonStyle(.glass)
        .disabled(!votes.ready || votes.saving)
        .accessibilityHint(book.title).accessibilityAddTraits(mine ? .isSelected : [])
      }
      if case .finished = list.source {
        Button("Not finished", systemImage: "minus.circle") {
          model.saved.unfinish(String(entry.id.dropFirst("finished/".count)), model: model)
        }.font(.caption.weight(.semibold)).buttonStyle(.glass)
      }
    }
  }

  private func kindChips(_ kinds: [BookKind]) -> some View {
    ScrollView(.horizontal) {
      GlassEffectContainer(spacing: 8) {
        HStack(spacing: 8) {
          ChipButton(title: "All", selected: kind == nil) { kind = nil }
          ForEach(kinds, id: \.self) { value in
            ChipButton(title: CatalogKinds.plural(value), selected: kind == value) { kind = kind == value ? nil : value }
          }
        }.padding(.vertical, 4)
      }
    }.scrollIndicators(.hidden).scrollClipDisabled()
  }

  private var statusMenu: some View {
    Menu {
      Picker("Status", selection: $status) {
        Text("Any status").tag(CollectionRule.Status?.none)
        ForEach(CollectionRule.Status.allCases, id: \.self) { value in
          Text(value.label).tag(CollectionRule.Status?.some(value))
        }
      }
    } label: {
      Label(status?.label ?? "Status", systemImage: "line.3.horizontal.decrease").font(.subheadline.weight(.semibold))
    }.buttonStyle(.glass).accessibilityLabel("Status").accessibilityValue(status?.label ?? "Any status")
  }

  private var sortMenu: some View {
    Menu {
      Picker("Sort", selection: $sort) {
        ForEach(Sort.allCases.filter { $0 != .progress || list.fromLibrary }, id: \.self) { Text($0.rawValue).tag($0) }
      }
    } label: {
      Label("Sort", systemImage: "arrow.up.arrow.down").labelStyle(.iconOnly).frame(width: 24, height: 24)
    }.buttonStyle(.glass).buttonBorderShape(.circle).accessibilityValue(sort.rawValue)
  }

  @ViewBuilder private func promptStatus(_ votes: CatalogVotes) -> some View {
    if let error = votes.error {
      Text(error).font(.subheadline).foregroundStyle(.secondary)
      if !votes.ready, let kind = list.kind {
        Button("Retry") { Task { await votes.load(kind, model: model) } }.buttonStyle(.glass)
      }
    } else {
      Text("One pick per question. Tap your pick again to remove it. Only totals are shared.")
        .font(.subheadline).foregroundStyle(.secondary)
    }
  }

  private func shown(_ all: [TitleEntry]) -> [TitleEntry] {
    let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
    let rows = all.filter { entry in
      if let kind, entry.kind != kind { return false }
      if let status, entry.item.map(model.status) != status { return false }
      return term.isEmpty || ([entry.title, entry.author] + (entry.book?.aliases ?? [])).joined(separator: " ")
        .localizedStandardContains(term)
    }
    func order(_ a: String, _ b: String) -> Bool { a.localizedStandardCompare(b) == .orderedAscending }
    func done(_ entry: TitleEntry) -> Double { entry.item.flatMap { model.positions[$0.id]?.done } ?? 0 }
    switch sort {
    case .standard: return rows
    case .title: return rows.sorted { order($0.title, $1.title) }
    case .author:
      return rows.sorted { $0.author == $1.author ? order($0.title, $1.title) : order($0.author, $1.author) }
    case .newest: return rows.sorted { $0.date > $1.date }
    case .progress: return rows.sorted { done($0) > done($1) }
    }
  }
}

extension CollectionRule.Status {
  var label: String {
    switch self {
    case .new: "Not started"
    case .started: "In progress"
    case .finished: "Finished"
    }
  }
}

/// The filter chip of all lists.
struct ChipButton: View {
  let title: String
  let selected: Bool
  let action: () -> Void
  @Environment(\.accent) private var accent

  var body: some View {
    Button(action: action) {
      Text(title).font(.subheadline.weight(.semibold)).lineLimit(1).fixedSize().frame(minHeight: 26)
    }
    .buttonStyle(.glass).tint(selected ? accent : Color.primary)
    .accessibilityAddTraits(selected ? .isSelected : [])
  }
}
