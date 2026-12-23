import AIOBooksKit
import SwiftUI

struct CatalogTile: View {
  @Environment(Theme.self) private var theme
  let book: Book
  let source: String
  var rank: Int? = nil
  var illuminate = false
  var shortTitle = false
  var showsOwnership = false
  var open: (() -> Void)? = nil

  @Environment(AppModel.self) private var model
  @Environment(\.dynamicTypeSize) private var type
  @State private var hovered = false

  var body: some View {
    Button {
      if let open { open() }
      else { model.router.detail(book, source: source) }
    } label: {
      VStack(alignment: .leading, spacing: 5) {
        CatalogCover(book: book, source: source, illuminate: illuminate)
          .overlay(alignment: .topLeading) {
            if let rank {
              Text(rank.formatted()).font(.caption.bold().monospacedDigit())
                .padding(.horizontal, 8).padding(.vertical, 4)
                .foregroundStyle(.white).background(.black.opacity(0.75), in: Capsule())
                .padding(6).accessibilityLabel("Rank \(rank)")
            }
          }
        Text(shortTitle && theme.prefs.shortTitles ? book.shortTitle : book.title).font(.bookCaption).lineLimit(type.isAccessibilitySize ? nil : 4)
          .fixedSize(horizontal: false, vertical: true)
        Text(book.author.isEmpty ? "Unknown" : book.author)
          .font(.caption).foregroundStyle(.secondary).lineLimit(2)
        if showsOwnership, model.ownedBook(book) != nil { InYourLibraryBadge() }
        if let rating = model.catalog.rating(book), rating.average != nil {
          CatalogRatingLabel(rating: rating).foregroundStyle(.secondary)
        }
      }
      .multilineTextAlignment(.leading)
      .frame(maxWidth: .infinity, alignment: .leading)
      .contentShape(.rect)
      .accessibilityElement(children: .combine)
    }
    .buttonStyle(CatalogTilePressStyle(prepare: prepare))
    .onHover { hovered = $0 }
    .task(id: hovered) {
      guard hovered else { return }
      do {
        try await Task.sleep(for: .milliseconds(230))
        await prepare()
      } catch { model.expired(error) }
    }
    .onAppear { model.catalog.queueRating(book, model: model) }
  }

  private func prepare() async {
    do { _ = try await model.catalog.detail(book, client: model.client) }
    catch { model.expired(error) }
  }
}

private struct CatalogTilePressStyle: ButtonStyle {
  let prepare: () async -> Void
  @Environment(\.reducedMotion) private var reduce

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .scaleEffect(configuration.isPressed && !reduce ? 0.985 : 1)
      .animation(reduce ? nil : .easeOut(duration: 0.16), value: configuration.isPressed)
      .task(id: configuration.isPressed) {
        if configuration.isPressed { await prepare() }
      }
  }
}

struct CatalogRatingLabel: View {
  let rating: Rating?

  var body: some View {
    if let rating, let average = rating.average {
      let score = average.formatted(.number.precision(.fractionLength(1)).locale(Locale(identifier: "en_US")))
      let star = Image(systemName: "star.fill")
      ViewThatFits(in: .horizontal) {
        Text("\(star) \(score) / 5 · \(catalogCount(rating.count)) · \(rating.provider)")
        Text("\(star) \(score) · \(catalogCount(rating.count))")
        Text("\(star) \(score)")
      }
      .font(.caption).lineLimit(1)
      .accessibilityElement(children: .ignore)
      .accessibilityLabel("Rated \(score) out of 5 by \(rating.count) on \(rating.provider)")
    } else {
      Text("No rating available").font(.caption).foregroundStyle(.secondary)
    }
  }
}

struct CatalogCategoryChips: View {
  @Environment(\.accent) private var accent
  @Binding var kind: BookKind
  var includesAll = false
  var hover: ((BookKind) -> Void)? = nil

  static let allKinds = BookKind(rawValue: "")

  var body: some View {
    ScrollView(.horizontal) {
      GlassEffectContainer(spacing: 8) {
        HStack(spacing: 8) {
          ForEach((includesAll ? [Self.allKinds] : []) + CatalogKinds.all, id: \.self) { category in
            chip(category)
          }
        }
        .padding(.vertical, 4)
      }
    }
    .scrollIndicators(.hidden)
    .accessibilityElement(children: .contain)
    .accessibilityLabel(includesAll ? "Search categories" : "Categories")
  }

  private func chip(_ category: BookKind) -> some View {
    let title = category == Self.allKinds ? "All"
      : includesAll ? CatalogKinds.plural(category) : CatalogKinds.singular(category)
    return Button {
      kind = category
    } label: {
      Text(title).font(.subheadline.weight(.semibold)).frame(minHeight: 26)
    }
    .buttonStyle(.glass)
    .tint(category == kind ? accent : Color.primary)
    .accessibilityAddTraits(category == kind ? .isSelected : [])
    .onHover { if $0 { hover?(category) } }
  }
}

// Exact offsets are needed only when a button is pressed or votes reorder a list.
// Keep them out of SwiftUI observation during inertial scrolling.
private final class CatalogOffset {
  var value: CGFloat = 0
}

struct CatalogRail<Items: RandomAccessCollection, Content: View>: View where Items.Element: Identifiable {
  let items: Items
  let title: String
  var total: Int? = nil
  var viewAll: (() -> Void)? = nil
  var nearEnd: (() -> Void)? = nil
  @ViewBuilder let content: (Items.Element) -> Content

  private struct Metrics: Equatable {
    var offset: CGFloat = 0
    var width: CGFloat = 0
    var content: CGFloat = 0
  }

  @Environment(\.reducedMotion) private var reduce
  @State private var position = ScrollPosition()
  @State private var offset = CatalogOffset()
  @State private var width: CGFloat = 0
  @State private var overflowing = false
  @State private var atStart = true
  @State private var atEnd = true

  var body: some View {
    VStack(alignment: .leading, spacing: 9) {
      ViewThatFits(in: .horizontal) {
        HStack(alignment: .firstTextBaseline) {
          heading.fixedSize()
          Spacer(minLength: 4)
          controls
        }
        VStack(alignment: .leading, spacing: 6) {
          heading
          controls
        }
      }
      ScrollView(.horizontal) {
        LazyHStack(alignment: .top, spacing: 14) {
          ForEach(items) { item in
            content(item).scrollTransition(.interactive, axis: .horizontal) { [reduce] view, phase in
              view.scaleEffect(reduce || phase.isIdentity ? 1 : 0.96)
                .opacity(reduce || phase.isIdentity ? 1 : 0.84)
            }
          }
        }
        .padding(.vertical, 6)
      }
      .scrollIndicators(.hidden)
      .scrollPosition($position)
      .onScrollGeometryChange(for: Metrics.self) { geometry in
        Metrics(offset: geometry.visibleRect.minX, width: geometry.containerSize.width,
                content: geometry.contentSize.width)
      } action: { _, metrics in
        offset.value = metrics.offset
        if width != metrics.width { width = metrics.width }
        let overflow = metrics.content > metrics.width + 2
        let first = metrics.offset <= 1
        let last = metrics.offset + metrics.width >= metrics.content - 1
        if overflowing != overflow { overflowing = overflow }
        if atStart != first { atStart = first }
        if atEnd != last { atEnd = last }
        if metrics.width > 0, metrics.content - metrics.offset < metrics.width * 1.6 { nearEnd?() }
      }
    }
    .accessibilityElement(children: .contain)
  }

  private var heading: some View {
    Text(title).font(.shelfHeading).accessibilityAddTraits(.isHeader)
  }

  private var controls: some View {
    GlassEffectContainer(spacing: 8) {
      HStack(spacing: 8) {
        if let viewAll, let total {
          Button("View all · \(total)", action: viewAll)
            .accessibilityLabel("\(title) – view all").accessibilityValue("\(total) titles")
        }
        if viewAll != nil || overflowing {
          arrow("Back", icon: "chevron.backward", direction: -1)
            .disabled(atStart)
          arrow("Next", icon: "chevron.forward", direction: 1)
            .disabled(atEnd)
        }
      }.buttonStyle(.glass)
    }
  }

  private func arrow(_ label: String, icon: String, direction: CGFloat) -> some View {
    Button(label, systemImage: icon) {
      withAnimation(reduce ? nil : .smooth(duration: 0.32)) {
        position.scrollTo(x: max(0, offset.value + direction * width * 0.8))
      }
    }.labelStyle(.iconOnly)
  }
}

struct CatalogBookEntry: Identifiable {
  let book: Book
  let index: Int
  var preserveOccurrence = false
  var id: String { preserveOccurrence ? "\(index)/\(book.id)" : book.id }
}

struct CatalogShelf: View {
  let group: CatalogGroup
  let source: String
  var eager = false
  let open: () -> Void
  @Environment(AppModel.self) private var model
  @State private var limit = 12
  @ScaledMetric(relativeTo: .body) private var width = 126.0

  var body: some View {
    let entries = group.items.enumerated().map { CatalogBookEntry(book: $1, index: $0, preserveOccurrence: true) }
    CatalogRail(
      items: entries.prefix(limit), title: group.title, total: group.items.count,
      viewAll: open, nearEnd: { if limit < entries.count { limit += 12 } }
    ) { entry in
      CatalogTile(book: entry.book, source: source + "/" + entry.id,
                  rank: group.title.hasPrefix("Top 10") ? entry.index + 1 : nil,
                  shortTitle: true, showsOwnership: true)
        .frame(width: min(width, 230))
    }
    .task {
      guard eager else { return }
      // Unstructured main-actor tasks: a task group with @MainActor children crashes the isolation checker.
      let loads = group.items.prefix(8).filter { !$0.cover.isEmpty }.map { book in
        Task {
          do {
            _ = try await CatalogArtwork.image(
              book.cover, alternate: "", client: model.client, covers: model.covers)
          } catch { model.expired(error) }
        }
      }
      await withTaskCancellationHandler {
        for load in loads { await load.value }
      } onCancel: {
        for load in loads { load.cancel() }
      }
    }
  }
}

struct CatalogGrid<Content: View>: View {
  let entries: [CatalogBookEntry]
  var usesCoverSize = true
  @ViewBuilder let content: (CatalogBookEntry) -> Content
  @Environment(Theme.self) private var theme
  @ScaledMetric(relativeTo: .body) private var minWidth = 128.0

  var body: some View {
    LazyVGrid(columns: [GridItem(.adaptive(minimum: min(minWidth * (usesCoverSize ? theme.prefs.coverScale : 1), 260)), spacing: 16, alignment: .top)],
              alignment: .leading, spacing: 22) {
      ForEach(entries) { entry in content(entry).rise(entry.index, lazyCell: true) }
    }
  }
}

struct CatalogPrompt: Identifiable {
  let code: RecommendationPrompt
  let title: String
  let description: String
  var id: String { code.rawValue }

  static let all: [Self] = [
    .init(code: .favorite, title: "Which story stays with you?", description: "The one you keep coming back to."),
    .init(code: .surprise, title: "What deserves more attention?", description: "Share a hidden gem from the catalog."),
    .init(code: .escape, title: "Where would you spend a weekend?", description: "Pick a world you could disappear into."),
    .init(code: .starter, title: "Where should a newcomer begin?", description: "Choose a first title for a friend."),
  ]
}

@MainActor @Observable final class CatalogVotes {
  var picks: [Recommendation] = []
  var ready = false
  var error: String?
  var saving = false
  private var loading = false

  func load(_ kind: BookKind, model: AppModel) async {
    guard !loading, !ready else { return }
    loading = true
    error = nil
    defer { loading = false }
    do {
      let response = try await model.client.recommendations(kind: kind)
      try Task.checkCancellation()
      picks = response.picks
      ready = true
    } catch {
      if !model.expired(error), !Task.isCancelled { self.error = errorMessage(error) }
    }
  }

  func ranked(_ prompt: CatalogPrompt, in books: [Book]) -> [Book] {
    let byID = Dictionary(books.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
    return picks.filter { $0.prompt == prompt.id }.compactMap { byID[$0.id] }
  }

  func vote(for book: Book, prompt: CatalogPrompt) -> Recommendation? {
    picks.first { $0.id == book.id && $0.prompt == prompt.id }
  }

  func save(_ book: Book, prompt: CatalogPrompt, kind: BookKind, model: AppModel) async {
    guard ready, !saving else { return }
    saving = true
    error = nil
    defer { saving = false }
    do {
      let id = vote(for: book, prompt: prompt)?.mine == true ? nil : book.id
      picks = try await model.client.recommendations(kind: kind, prompt: prompt.code, id: id).picks
    } catch {
      if !model.expired(error) { self.error = errorMessage(error) }
    }
  }
}

struct CatalogCollection: Identifiable {
  let id = UUID()
  let title: String
  let books: [Book]
  var prompt: CatalogPrompt? = nil
  var promptOffset = 0
}

struct CatalogCollectionView: View {
  let collection: CatalogCollection
  let kind: BookKind
  let votes: CatalogVotes

  private enum Sort: String, CaseIterable {
    case catalog = "Catalog order", title = "Title A–Z", newest = "Newest first"
  }

  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @Environment(\.reducedMotion) private var reduce
  @Namespace private var zoom
  @State private var filter = ""
  @State private var sort = Sort.catalog
  @State private var path: [Route.Selection] = []
  @State private var position = ScrollPosition(idType: String.self)
  @State private var offset = CatalogOffset()

  private var entries: [CatalogBookEntry] {
    let term = filter.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    let books: [Book]
    if let prompt = collection.prompt {
      books = catalogUnique(votes.ranked(prompt, in: collection.books)
        + Array(collection.books.dropFirst(collection.promptOffset)) + collection.books)
    } else {
      books = collection.books
    }
    let entries = books.enumerated().map {
      CatalogBookEntry(book: $1, index: $0, preserveOccurrence: collection.prompt == nil)
    }.filter { entry in
      term.isEmpty || ([entry.book.title, entry.book.author] + entry.book.aliases)
        .joined(separator: " ").lowercased().contains(term)
    }
    switch sort {
    case .catalog: return entries
    case .title:
      return entries.sorted {
        $0.book.title.compare($1.book.title, locale: Locale(identifier: "en")) == .orderedAscending
      }
    case .newest:
      return entries.sorted { year($0.book) > year($1.book) }
    }
  }

  var body: some View {
    NavigationStack(path: $path) {
      let filtered = entries
      ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          filters
          Text("\(filtered.count) " + (filtered.count == 1 ? "title" : "titles")).font(.subheadline).foregroundStyle(.secondary)
          if collection.prompt != nil { promptStatus }
          if filtered.isEmpty {
            ContentUnavailableView {
              Label("No matching titles", systemImage: "magnifyingglass")
            } actions: {
              if !filter.isEmpty { Button("Clear search") { filter = "" }.buttonStyle(.glass) }
            }
          } else {
            CatalogGrid(entries: filtered) { row in
              collectionTile(row)
            }.scrollTargetLayout()
          }
        }
        .padding().frame(maxWidth: 1050).frame(maxWidth: .infinity)
      }
      .scrollPosition($position)
      .onScrollGeometryChange(for: CGFloat.self) { $0.visibleRect.minY } action: { _, current in
        offset.value = current
      }
      .onChange(of: votes.picks) {
        if collection.prompt != nil { position.scrollTo(y: offset.value) }
      }
      .onChange(of: filter) { position.scrollTo(edge: .top) }
      .onChange(of: sort) { position.scrollTo(edge: .top) }
      .livingCanvas(paused: !path.isEmpty)
      .navigationTitle(collection.title)
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
      }
      .navigationDestination(for: Route.Selection.self) { selection in
        DetailView(book: selection.book).bookZoom(selection.source, in: zoom, reduce: reduce)
      }
    }
    .environment(\.coverNamespace, zoom)
    .presentationSizing(.page)
  }

  private var filters: some View {
    ViewThatFits(in: .horizontal) {
      HStack { filterField; sortPicker }
      VStack(alignment: .leading) { filterField; sortPicker }
    }
  }

  private var filterField: some View {
    TextField("Filter by title or author …", text: $filter)
      .textFieldStyle(.roundedBorder)
      .accessibilityLabel("Filter collection")
  }

  private var sortPicker: some View {
    Picker("Sort by", selection: $sort) {
      ForEach(Sort.allCases, id: \.self) { Text($0.rawValue).tag($0) }
    }.pickerStyle(.menu).fixedSize()
  }

  @ViewBuilder private var promptStatus: some View {
    if let error = votes.error {
      Text(error).font(.subheadline).foregroundStyle(.secondary)
      if !votes.ready {
        Button("Retry") { Task { await votes.load(kind, model: model) } }.buttonStyle(.glass)
      }
    } else if !votes.ready {
      CatalogShelfPlaceholder()
    } else {
      Text("One pick per question. Tap your pick again to remove it. Only totals are shared.")
        .font(.subheadline).foregroundStyle(.secondary)
    }
  }

  private func collectionTile(_ row: CatalogBookEntry) -> some View {
    let source = "discovery/collection/\(collection.id)/\(row.id)"
    return VStack(alignment: .leading, spacing: 8) {
      CatalogTile(
        book: row.book, source: source,
        rank: collection.title.hasPrefix("Top 10") ? row.index + 1 : nil, illuminate: row.index == 0,
        shortTitle: true, showsOwnership: true
      ) {
        path.append(.init(book: row.book, source: source))
      }
      if let prompt = collection.prompt {
        let vote = votes.vote(for: row.book, prompt: prompt)
        let mine = vote?.mine == true
        Button((mine ? "✓ Your pick" : "Recommend") + (vote.map { " · \($0.count)" } ?? "")) {
          Task { await votes.save(row.book, prompt: prompt, kind: kind, model: model) }
        }
        .font(.footnote.weight(.semibold)).buttonStyle(.bordered).buttonBorderShape(.capsule)
        .disabled(!votes.ready || votes.saving)
        .accessibilityHint(row.book.title)
        .accessibilityAddTraits(mine ? .isSelected : [])
      }
    }
  }

  private func year(_ book: Book) -> Int { Int(catalogText(book.year) ?? "") ?? 0 }
}

struct DiscoveryLanguageMenu: View {
  @Binding var selection: String
  static let options = [("", "All languages"), ("de", "German"), ("en", "English"), ("fr", "French")]

  var body: some View {
    let name = Self.options.first { $0.0 == selection }?.1 ?? "All languages"
    Menu {
      Picker("Language", selection: $selection) {
        ForEach(Self.options, id: \.0) { Text($0.1).tag($0.0) }
      }
    } label: {
      Label(selection.isEmpty ? "All" : selection.uppercased(), systemImage: "globe")
        .font(.subheadline.weight(.semibold)).lineLimit(1).fixedSize().frame(minHeight: 26)
    }
    .buttonStyle(.glass)
    .accessibilityLabel("Language")
    .accessibilityValue(name)
  }
}

struct CatalogShelfPlaceholder: View {
  var body: some View {
    HStack(spacing: 12) {
      ForEach(0..<3) { _ in
        RoundedRectangle(cornerRadius: 12).fill(.quaternary)
          .aspectRatio(0.68, contentMode: .fit)
      }
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("Loading catalog")
  }
}
