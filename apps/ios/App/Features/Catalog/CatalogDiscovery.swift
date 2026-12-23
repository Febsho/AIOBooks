import AIOBooksKit
import SwiftUI

struct DiscoveryView: View {
  @Environment(AppModel.self) private var model
  @Environment(\.reducedMotion) private var reduce
  @State private var kind = BookKind.audio
  @State private var loadedKind: BookKind?
  @State private var votes = CatalogVotes()
  @State private var state: CatalogLoad<[CatalogGroup]> = .loading
  @State private var reload = 0
  @State private var collection: CatalogCollection?

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 26) {
        CatalogCategoryChips(kind: $kind, hover: preload)
        introduction
        switch state {
        case .loading:
          LoadingView(message: "Loading catalog …").frame(minHeight: 180)
        case .failed(let message):
          ErrorView(message: message) { reload += 1 }
        case .value(let groups):
          if groups.isEmpty {
            ContentUnavailableView {
              Label("The catalog is temporarily unavailable.", systemImage: "books.vertical")
            } actions: {
              Button("Retry") { reload += 1 }.buttonStyle(.glass)
            }
          } else {
            CatalogDiscoveryContent(kind: kind, groups: groups, votes: votes, collection: $collection)
              .transition(.opacity)
          }
        }
        Text("Monthly and yearly rankings reflect catalog trends recorded since setup.")
          .font(.footnote).foregroundStyle(.secondary)
      }
      .padding(.horizontal, 20).padding(.vertical, 16)
      .frame(maxWidth: 1200).frame(maxWidth: .infinity)
    }
    .livingCanvas(paused: collection != nil)
    .sheet(item: $collection) { selection in
      CatalogCollectionView(collection: selection, kind: kind, votes: votes)
    }
    .task(id: [kind.rawValue, String(reload), String(catalogUTCDay)]) { await load(kind) }
    .refreshable { await load(kind) }
    .onAppear { model.category = kind }
  }

  private var introduction: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text("Discover").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
      Text(CatalogKinds.plural(kind)).font(.bookHeading).accessibilityAddTraits(.isHeader)
      ViewThatFits(in: .horizontal) {
        HStack(spacing: 14) { libraryLinks }
        VStack(alignment: .leading, spacing: 8) { libraryLinks }
      }
      .font(.subheadline.weight(.semibold))
    }
  }

  @ViewBuilder private var libraryLinks: some View {
    if let url = siblingURL("bookorbit", path: "/library/1") { Link("BookOrbit ↗", destination: url) }
    if let url = siblingURL("bookshelf") { Link("Audiobookshelf ↗", destination: url) }
  }

  private func preload(_ category: BookKind) {
    Task {
      do { _ = try await model.catalog.groups(category, client: model.client) }
      catch { model.expired(error) }
    }
  }

  private func load(_ selected: BookKind) async {
    model.category = selected
    if selected != loadedKind {
      state = .loading
      votes = CatalogVotes()
      loadedKind = selected
    }
    do {
      let groups = try await model.catalog.groups(selected, client: model.client)
      guard !Task.isCancelled, selected == kind else { return }
      withAnimation(reduce ? nil : .easeInOut(duration: 0.22)) {
        state = .value(groups.filter { !$0.items.isEmpty })
      }
    } catch {
      if !model.expired(error), !Task.isCancelled, selected == kind {
        state = .failed(errorMessage(error))
      }
    }
  }
}

private struct CatalogDiscoveryContent: View {
  let kind: BookKind
  let groups: [CatalogGroup]

  private struct Card: Identifiable {
    let title: String
    var description = ""
    let books: [Book]
    let tally: String
    var icon: String? = nil
    var color: Color? = nil
    var prompt: CatalogPrompt? = nil
    var offset = 0
    var preview: [Book]? = nil
    var id: String { title }
  }

  private static let publishers = [
    "Marvel", "DC", "Image Comics", "Dark Horse", "IDW", "BOOM! Studios",
    "Fantagraphics", "Dynamite", "Archie",
  ]

  private static let genres: [(String, String, String, String)] = [
    ("Fantasy", "fantasy|dragons|magic", "#7353ee", "sparkles"),
    ("Mystery", "mystery|mysteries|crime|clues|noir|beneath the surface", "#007bd2", "magnifyingglass"),
    ("Romance", "love|hearts racing", "#ee3867", "heart"),
    ("Sci-Fi", "spaceship|tomorrow|time loops|beyond earth|alien|future", "#445ad9", "atom"),
    ("Adventure", "adventure|unknown|high seas|last mission|mask", "#008974", "mountain.2"),
    ("Horror", "ghost|midnight|strange encounters|shadows in the hall|demons", "#a13881", "moon.stars"),
    ("Biography", "lives|true stories", "#be5a14", "person"),
    ("Thrillers", "thriller|one more night", "#b53545", "bolt"),
  ]

  @Environment(AppModel.self) private var model
  let votes: CatalogVotes
  @Binding var collection: CatalogCollection?
  @ScaledMetric(relativeTo: .body) private var cardWidth = 196.0

  var body: some View {
    let books = catalogUnique(groups.flatMap(\.items))
    let publishers = kind == .comic ? groups.filter { Self.publishers.contains($0.title) } : []
    LazyVStack(alignment: .leading, spacing: 27) {
      Button("All \(catalogCount(books.count)) titles ↗") {
        collection = .init(title: CatalogKinds.plural(kind), books: books)
      }.buttonStyle(.glass)
      if !books.isEmpty {
        CatalogSpotlight(books: CatalogSpotlight.popular(groups))
      }
      deck("Browse by Publisher", cards: publishers.map {
        Card(title: $0.title, books: $0.items, tally: "\($0.items.count) comics ↗")
      })
      deck("Curated Lists", cards: curated(books, publishers: publishers))
      deck("Community Prompts", cards: promptCards(books))
      deck("Browse by Genre", cards: genreCards())
      ForEach(Array(groups.enumerated()), id: \.offset) { index, group in
        CatalogShelf(group: group, source: "discovery/\(kind.rawValue)/shelf/\(index)", eager: index == 0) {
          collection = .init(title: group.title, books: group.items)
        }.rise(index)
      }
    }
    .task(id: kind) { await votes.load(kind, model: model) }
  }

  @ViewBuilder private func deck(_ title: String, cards: [Card]) -> some View {
    if !cards.isEmpty {
      var seen = Set<String>()
      CatalogRail(items: cards.filter { seen.insert($0.id).inserted }, title: title) { card in
        Button {
          collection = .init(title: card.title, books: card.books, prompt: card.prompt, promptOffset: card.offset)
        } label: {
          VStack(alignment: .leading, spacing: 7) {
            if let icon = card.icon {
              Image(systemName: icon).font(.title2).foregroundStyle(card.color ?? .accentColor)
                .frame(height: 30)
                .accessibilityHidden(true)
            } else {
              CatalogCoverStack(books: card.preview ?? card.books)
                .frame(height: 107).frame(maxWidth: .infinity)
            }
            Text(card.title).font(.headline)
            if !card.description.isEmpty {
              Text(card.description).font(.footnote).foregroundStyle(.secondary)
            }
            Text(card.tally).font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
          }
          .padding(13).frame(width: min(cardWidth, 310), alignment: .leading)
          .background(card.color?.opacity(0.13) ?? Color.primary.opacity(0.06), in: .rect(cornerRadius: 16))
          .contentShape(.rect(cornerRadius: 16))
          .multilineTextAlignment(.leading)
          .accessibilityElement(children: .combine)
        }.buttonStyle(.plain)
      }
    }
  }

  private func curated(_ books: [Book], publishers: [CatalogGroup]) -> [Card] {
    let currentYear = Calendar.current.component(.year, from: Date())
    let fresh = books.filter { (currentYear - 1...currentYear).contains(year($0)) }
    let old = books.filter { year($0) > 0 && year($0) < currentYear - 20 }.sorted { year($0) < year($1) }
    let rated = books.filter { ($0.rating?.count ?? 0) >= 10 }.sorted {
      ($0.rating?.average ?? 0) > ($1.rating?.average ?? 0)
    }
    var lists = [
      list("Fresh off the Press", "New arrivals from the last two years.", fresh),
      list("Across the Decades", "Older favorites, starting with the earliest releases.", old),
      list("The Shortlist", "Highest scores among titles with at least ten ratings.", Array(rated.prefix(30))),
    ]
    for group in groups.filter({ !publishers.contains($0) }).prefix(8) {
      if group.title == "Across the Charts · Apple Books" {
        lists.insert(list(group.title, "A mix of bestsellers from the US, UK, Germany and France.", group.items), at: 0)
      } else {
        let description = group.title.hasPrefix("Top 10") ? "Follow the latest shifts in your catalog."
          : "Explore the full selection of \(CatalogKinds.plural(kind).lowercased())."
        lists.append(list(group.title, description, group.items))
      }
    }
    return lists.filter { !$0.books.isEmpty }
  }

  private func list(_ title: String, _ description: String, _ books: [Book]) -> Card {
    Card(title: title, description: description, books: books,
         tally: "\(books.count) \(books.count == 1 ? "title" : "titles")  ↗")
  }

  private func year(_ book: Book) -> Int { Int(catalogText(book.year) ?? "") ?? 0 }

  private func genreCards() -> [Card] {
    Self.genres.compactMap { name, pattern, color, icon in
      let books = catalogUnique(groups.filter {
        $0.title.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
      }.flatMap(\.items))
      guard !books.isEmpty else { return nil }
      return Card(title: name, books: books, tally: "\(books.count) \(books.count == 1 ? "title" : "titles")",
                  icon: icon, color: Color(rgb: color))
    }
  }

  private func promptCards(_ books: [Book]) -> [Card] {
    let ids = Set(books.map(\.id))
    return CatalogPrompt.all.enumerated().map { index, prompt in
      let count = votes.picks.filter { $0.prompt == prompt.id && ids.contains($0.id) }.reduce(0) { $0 + $1.count }
      let ranked = catalogUnique(votes.ranked(prompt, in: books) + Array(books.dropFirst(index * 5)) + books)
      return Card(title: prompt.title, description: prompt.description, books: books,
                  tally: count > 0 ? "\(count) \(count == 1 ? "vote" : "votes") · View picks ↗" : "Add your pick ↗",
                  prompt: prompt, offset: index * 5, preview: Array(ranked.prefix(3)))
    }
  }
}

private struct CatalogCoverStack: View {
  let books: [Book]
  @Environment(\.reducedMotion) private var reduce
  @Environment(\.scenePhase) private var phase
  @State private var opened = false

  var body: some View {
    let fan = reduce || opened || phase != .active
    ZStack {
      ForEach(Array(books.prefix(3).enumerated().reversed()), id: \.offset) { index, book in
        CatalogCover(book: book, pixelLimit: 320)
          .frame(width: book.kind == .audio ? 83 : 63)
          .rotationEffect(.degrees(!fan || index == 0 ? 0 : index == 1 ? -11 : 11))
          .offset(x: !fan || index == 0 ? 0 : index == 1 ? -29 : 29)
      }
    }.accessibilityHidden(true)
      .onScrollVisibilityChange(threshold: 0.1) { visible in
        if visible && !opened {
          withAnimation(reduce ? nil : .spring(duration: 0.68, bounce: 0.24)) { opened = true }
        }
      }
  }
}

private struct CatalogSpotlight: View {
  let books: [Book]
  var body: some View {
    let picks = Array(catalogUnique(books).prefix(8))
    if !picks.isEmpty {
      BookDeck(items: picks, key: \.id) { book, selected in
        SpotlightCard(book: book, rank: (picks.firstIndex { $0.id == book.id } ?? 0) + 1,
                      selected: selected)
      }
    }
  }

  /// The charts that say what is popular right now, best source first.
  static func popular(_ groups: [CatalogGroup]) -> [Book] {
    let names = ["Across the Charts", "Trending", "Voices Around the World", "Top 10", "Popular"]
    for name in names {
      if let group = groups.first(where: { $0.title.hasPrefix(name) && !$0.items.isEmpty }) {
        return group.items
      }
    }
    return groups.first?.items ?? []
  }
}

private struct SpotlightCard: View {
  let book: Book
  let rank: Int
  let selected: Bool
  @Environment(AppModel.self) private var model
  @Environment(Theme.self) private var theme
  @Environment(\.horizontalSizeClass) private var width
  @Environment(\.dynamicTypeSize) private var type
  @State private var palette: [CatalogCoverColor] = []
  private var source: String { "discovery/spotlight/" + book.id }

  var body: some View {
    let layout = width == .regular && !type.isAccessibilitySize
      ? AnyLayout(HStackLayout(spacing: 32)) : AnyLayout(VStackLayout(spacing: 20))
    let colors = palette.isEmpty ? [theme.accent(book.kind)] : palette.map(\.color)
    layout {
      Button { model.router.detail(book, source: source) } label: {
        CatalogCover(book: book, source: source, palette: { palette = $0 })
          .frame(maxWidth: book.kind == .audio ? 180 : 136)
          .shadow(color: .black.opacity(0.45), radius: 8, y: 7)
      }.buttonStyle(.plain).accessibilityLabel(book.title)
      details(book)
    }
    .padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(LinearGradient(colors: colors.map { $0.opacity(0.62) } + [.black.opacity(0.38)],
                               startPoint: .topTrailing, endPoint: .bottomLeading))
    .clipShape(.rect(cornerRadius: 28))
    .overlay { RoundedRectangle(cornerRadius: 28).strokeBorder(.white.opacity(0.15)) }
    .transformPreference(ArtworkLight.self) { value in
      if selected { value = colors }
    }
  }

  private func details(_ book: Book) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      Text(rank == 1 ? "Most popular right now" : "Popular · #\(rank)").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
      Text(book.title).font(.bookHeading)
        .lineLimit(type.isAccessibilitySize ? 6 : 2, reservesSpace: !type.isAccessibilitySize)
        .minimumScaleFactor(0.75)
        .accessibilityAddTraits(.isHeader)
      let evidence = [book.author, catalogText(book.year) ?? ""].filter { !$0.isEmpty }
      Text(evidence.isEmpty ? " " : evidence.joined(separator: " · ")).foregroundStyle(.secondary)
        .lineLimit(type.isAccessibilitySize ? nil : 1)
      Button("View details ↗") { model.router.detail(book, source: source) }.buttonStyle(.glass)
    }.frame(maxWidth: .infinity, alignment: .leading)
  }

}
