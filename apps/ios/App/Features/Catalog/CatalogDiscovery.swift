import AIOBooksKit
import SwiftUI

struct DiscoveryView: View {
  @Environment(AppModel.self) private var model
  @Environment(\.reducedMotion) private var reduce
  @State private var kind = BookKind(rawValue: Preferences.load().discoveryKind)
  @State private var loadedKind: BookKind?
  @State private var votes = CatalogVotes()
  @State private var state: CatalogLoad<[CatalogGroup]> = .loading
  @State private var reload = 0
  @State private var collection: CatalogCollection?
  @State private var recent: [BookKind: [String]] = [:]
  @State private var random = false
  @Environment(Theme.self) private var theme
  private var language: String { theme.prefs.discoveryLanguage }

  fileprivate static let charts = ["Across the Charts", "Trending", "Voices Around the World", "Top 10", "Popular"]

  private var visibleGroups: [CatalogGroup] {
    guard loadedKind == kind, case .value(let groups) = state else { return [] }
    let hidden = Set(model.saved.state?.hidden.map(\.id) ?? [])
    return groups.compactMap { group in
      let books = group.items.filter { allowed($0, hidden: hidden) }
      return books.isEmpty ? nil : CatalogGroup(title: group.title, items: books)
    }
  }

  private func allowed(_ book: Book, hidden: Set<String>) -> Bool {
    !hidden.contains(book.id) &&
      (language.isEmpty || book.lang.isEmpty || book.lang == language) &&
      (!theme.prefs.hideOwned || model.ownedBook(book) == nil)
  }

  var body: some View {
    @Bindable var theme = theme
    let groups = visibleGroups
    let prefixes = Self.charts + ["Apple Books", "Masterpieces"]
    let charts = groups.filter { group in prefixes.contains { group.title.hasPrefix($0) } }
      .flatMap(\.items).filter { $0.kind == kind }
    let pool = catalogUnique(charts.isEmpty ? groups.flatMap(\.items).filter { $0.kind == kind } : charts)
    GeometryReader { viewport in
      ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          HStack(spacing: 8) {
            CatalogCategoryChips(kind: $kind, hover: preload)
            DiscoveryLanguageMenu(selection: $theme.prefs.discoveryLanguage)
          }.padding(.horizontal, 16)
          if !groups.isEmpty {
            CatalogHero(groups: groups, height: viewport.size.height * 0.5,
                        wide: viewport.size.width >= 700, paused: collection != nil || random,
                        random: pool.isEmpty ? nil : { random = true })
              .id(kind)
              .transition(.opacity)
          }
          VStack(alignment: .leading, spacing: 26) {
            let hidden = Set(model.saved.state?.hidden.map(\.id) ?? [])
            SavedBookShelf(title: "New from your authors",
                           books: model.saved.followedNews.filter { allowed($0, hidden: hidden) },
                           source: "discovery/authors", showsOwnership: true)
            if hasLibraryLinks { introduction }
            switch loadedKind == kind ? state : .loading {
            case .loading:
              CatalogShelfPlaceholder()
            case .failed(let message):
              ErrorView(message: message) { reload += 1 }
            case .value(let allGroups):
              if allGroups.isEmpty {
                ContentUnavailableView {
                  Label("The catalog is temporarily unavailable.", systemImage: "books.vertical")
                } actions: {
                  Button("Retry") { reload += 1 }.buttonStyle(.glass)
                }
              } else if groups.isEmpty {
                ContentUnavailableView {
                  Label("No titles match your Discovery filters", systemImage: "books.vertical")
                } actions: {
                  Button("Reset filters") {
                    theme.prefs.discoveryLanguage = ""
                    theme.prefs.hideOwned = false
                  }.buttonStyle(.glass)
                }
              } else {
                CatalogDiscoveryContent(kind: kind, groups: groups, votes: votes, collection: $collection)
                  .transition(.opacity)
              }
            }
            Text("Monthly and yearly rankings reflect catalog trends recorded since setup.")
              .font(.footnote).foregroundStyle(.secondary)
          }
          .padding(.horizontal, 20).frame(maxWidth: 1200).frame(maxWidth: .infinity)
        }
        .padding(.vertical, 12)
      }
    }
    .livingCanvas(paused: collection != nil || random)
    .sheet(isPresented: $random) {
      CatalogRandomPicker(pool: pool, loading: loadedKind != kind || isLoading, recent: Binding(
        get: { recent[kind, default: []] },
        set: { recent[kind] = $0 }
      )) { book in
        model.router.detail(book)
      }
    }
    .onChange(of: model.router.randomRequested, initial: true) {
      guard model.router.randomRequested else { return }
      model.router.randomRequested = false
      random = true
    }
    .sheet(item: $collection) { selection in
      CatalogCollectionView(collection: selection, kind: kind, votes: votes)
    }
    .task(id: [kind.rawValue, String(reload), String(catalogUTCDay)]) { await load(kind) }
    .refreshable { await load(kind) }
    .onChange(of: theme.prefs.discoveryKind, initial: true) {
      kind = BookKind(rawValue: theme.prefs.discoveryKind)
    }
    .onAppear { model.category = kind }
  }

  private var isLoading: Bool {
    if case .loading = state { return true }
    return false
  }

  private var introduction: some View {
    ViewThatFits(in: .horizontal) {
      HStack(spacing: 14) { libraryLinks }
      VStack(alignment: .leading, spacing: 8) { libraryLinks }
    }
    .font(.subheadline.weight(.semibold))
  }

  private var hasLibraryLinks: Bool {
    siblingURL("bookorbit", path: "/library/1") != nil || siblingURL("bookshelf") != nil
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
  @Environment(\.accent) private var accent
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
      HStack {
        Text(CatalogKinds.plural(kind)).font(.shelfHeading).accessibilityAddTraits(.isHeader)
        Spacer()
        Button("View all · \(catalogCount(books.count))") {
          collection = .init(title: CatalogKinds.plural(kind), books: books)
        }.buttonStyle(.glass)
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
              Image(systemName: icon).font(.title2).foregroundStyle(card.color ?? accent)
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

private struct CatalogHero: View {
  let groups: [CatalogGroup]
  let height: CGFloat
  let wide: Bool
  let paused: Bool
  let random: (() -> Void)?
  @Environment(\.reducedMotion) private var reduce
  @Environment(\.effectsPaused) private var effectsPaused
  @Environment(\.scenePhase) private var phase
  @State private var selection = 0
  @State private var visible = false
  @GestureState private var touching = false

  var body: some View {
    let ordered = DiscoveryView.charts.lazy.compactMap { prefix in
      groups.first { $0.title.hasPrefix(prefix) && !$0.items.isEmpty }
    }.first?.items ?? groups.first?.items ?? []
    let picks = Array(catalogUnique(ordered).prefix(8))
    let playing = !reduce && !effectsPaused && visible && phase == .active && !paused && !touching
    if !picks.isEmpty {
      let index = min(selection, picks.count - 1)
      ZStack(alignment: .bottom) {
        CatalogHeroSlide(book: picks[index], rank: index + 1, wide: wide, height: height, playing: playing,
                         paged: picks.count > 1, random: random)
          .id(picks[index].id).transition(.opacity)
        if picks.count > 1 {
          HStack(spacing: 0) {
            ForEach(picks.indices, id: \.self) { i in
              Button { select(i) } label: {
                Capsule().fill(i == index ? Color.white : .white.opacity(0.45))
                  .frame(width: i == index ? 20 : 7, height: 7)
                  .frame(minWidth: 32, minHeight: 44)
                  .contentShape(Rectangle())
              }
              .buttonStyle(.plain)
              .accessibilityLabel("Show title \(i + 1) of \(picks.count)")
              .accessibilityAddTraits(i == index ? .isSelected : [])
            }
          }
        }
      }
      .contentShape(Rectangle())
      .simultaneousGesture(DragGesture(minimumDistance: 0)
        .updating($touching) { _, value, _ in value = true }
        .onEnded { drag in
          let dx = drag.translation.width
          guard abs(dx) > 42, abs(dx) > abs(drag.translation.height) else { return }
          select((index + (dx < 0 ? 1 : -1) + picks.count) % picks.count)
        })
      .onScrollVisibilityChange(threshold: 0.2) { visible = $0 }
      .task(id: [playing ? 1 : 0, index, picks.count]) {
        guard playing, picks.count > 1 else { return }
        do { try await Task.sleep(for: .seconds(7)) } catch { return }
        select((index + 1) % picks.count)
      }
      .onChange(of: picks.map(\.id)) { selection = 0 }
    }
  }

  private func select(_ index: Int) {
    withAnimation(reduce ? nil : .easeInOut(duration: 0.28)) { selection = index }
  }
}

private struct CatalogHeroSlide: View {
  let book: Book
  let rank: Int
  let wide: Bool
  let height: CGFloat
  let playing: Bool
  let paged: Bool
  let random: (() -> Void)?
  @Environment(AppModel.self) private var model
  @Environment(Theme.self) private var theme
  @Environment(\.canvasColor) private var canvas
  @Environment(\.reducedMotion) private var reduce
  @Environment(\.dynamicTypeSize) private var type
  @State private var backdrop: UIImage?
  @State private var enriched: Book?
  @State private var driftStart: Date?
  @State private var driftElapsed: TimeInterval = 0
  private var source: String { "discovery/hero/" + book.id }

  var body: some View {
    let horizontal = wide && !type.isAccessibilitySize
    let layout = horizontal ? AnyLayout(HStackLayout(spacing: 34)) : AnyLayout(VStackLayout(spacing: 12))
    layout {
      if !horizontal { cover }
      copy
      if horizontal { cover }
    }
    .padding(.horizontal, horizontal ? 44 : 16).padding(.top, 16).padding(.bottom, paged ? 44 : 16)
    .frame(maxWidth: 1200).frame(maxWidth: .infinity, alignment: .top)
    .background {
      GeometryReader { geometry in
        ZStack {
          theme.accent(book.kind).opacity(0.5)
          if let backdrop {
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !playing)) { context in
              let elapsed = driftElapsed + (driftStart.map { context.date.timeIntervalSince($0) } ?? 0)
              let drift = reduce ? 0 : (1 - cos(elapsed * .pi / 16)) / 2
              Image(uiImage: backdrop).resizable().scaledToFill()
                .frame(width: geometry.size.width, height: geometry.size.height)
                .clipped().scaleEffect(1.25 + 0.18 * drift)
                .offset(x: geometry.size.width * 0.03 * drift, y: -14 * drift)
                .blur(radius: 32)
            }
          }
          LinearGradient(colors: [.black.opacity(0.34), .black.opacity(0.75), canvas],
                         startPoint: .top, endPoint: .bottom)
        }
      }
      .clipped().accessibilityHidden(true)
    }
    .foregroundStyle(.white)
    .task(id: book.cover) {
      do {
        backdrop = try await CatalogArtwork.image(book.cover, alternate: "", client: model.client,
                                                 covers: model.covers, limit: 320)
      } catch { model.expired(error) }
    }
    .task(id: book.id) {
      guard book.description.isEmpty else { return }
      do {
        let detail = try await model.catalog.detail(book, client: model.client)
        if !Task.isCancelled { enriched = detail }
      } catch { model.expired(error) }
    }
    .onChange(of: playing, initial: true) {
      let now = Date()
      if let driftStart { driftElapsed += now.timeIntervalSince(driftStart) }
      driftStart = playing ? now : nil
    }
  }

  private var cover: some View {
    CatalogCover(book: book, source: source)
      .frame(width: wide && !type.isAccessibilitySize ? (book.kind == .audio ? 242 : 176)
        : max(110, min(book.kind == .audio ? 220 : 160, height * (book.kind == .audio ? 0.4 : 0.29))))
      .shadow(color: .black.opacity(0.6), radius: 16, y: 10)
  }

  private var copy: some View {
    VStack(alignment: .leading, spacing: 7) {
      Text("#\(rank) Popular today").font(.caption.weight(.bold))
        .padding(.horizontal, 10).padding(.vertical, 5).background(.black.opacity(0.48), in: Capsule())
      Text(theme.prefs.shortTitles ? book.shortTitle : book.title).font(.bookHeading).lineLimit(type.isAccessibilitySize ? nil : 2)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityAddTraits(.isHeader)
      if model.ownedBook(book) != nil { InYourLibraryBadge() }
      let info = enriched ?? book
      let facts = [info.author, catalogText(info.year) ?? "", info.subjects.first ?? ""].filter { !$0.isEmpty }
      if !facts.isEmpty { Text(facts.joined(separator: " · ")).font(.subheadline).lineLimit(2) }
      if !info.description.isEmpty {
        Text(info.description).font(.subheadline).foregroundStyle(.white.opacity(0.85)).lineLimit(wide ? 3 : 2)
          .fixedSize(horizontal: false, vertical: true)
      }
      ViewThatFits(in: .horizontal) {
        HStack(spacing: 8) { actions }
        VStack(alignment: .leading, spacing: 8) { actions }
      }
    }.frame(maxWidth: .infinity, alignment: .leading)
  }

  @ViewBuilder private var actions: some View {
    if let owned = model.ownedBook(book) {
      Button { model.open(owned, source: source) } label: { Text("Open in My Library").foregroundStyle(.black) }.buttonStyle(.glassProminent)
    } else {
      Button { model.router.detail(book, source: source) } label: { Text("Details").foregroundStyle(.black) }.buttonStyle(.glassProminent)
    }
    WishlistButton(book: book)
    if let random {
      Button(action: random) { Label("Random", systemImage: "die.face.5") }.buttonStyle(.glass)
    }
  }
}

private struct CatalogRandomPicker: View {
  @Environment(\.accent) private var accent
  @Environment(Theme.self) private var theme
  let pool: [Book]
  let loading: Bool
  @Binding var recent: [String]
  let detail: (Book) -> Void
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @Environment(\.reducedMotion) private var reduce
  @State private var attempt = 0
  @State private var reel: [Book] = []
  @State private var images: [String: UIImage] = [:]
  @State private var offset: CGFloat = 0
  @State private var winner: Book?
  @State private var genre = ""
  private var available: [Book] {
    let hidden = Set(model.saved.state?.hidden.map(\.id) ?? [])
    return pool.filter { !hidden.contains($0.id) }
  }
  private var genres: [String] { Set(available.flatMap(\.genres)).sorted() }
  private var eligible: [Book] {
    genre.isEmpty ? available : available.filter { $0.genres.contains(genre) }
  }
  private var result: Book? {
    guard let winner, eligible.contains(where: { $0.id == winner.id }) else { return nil }
    return winner
  }
  private let step: CGFloat = 102

  var body: some View {
    ScrollView {
      VStack(spacing: 16) {
        HStack {
          Text("Random").font(.title2.bold()).accessibilityAddTraits(.isHeader)
          Spacer()
          Button("Close", systemImage: "xmark") { dismiss() }.labelStyle(.iconOnly).buttonStyle(.glass)
        }
        if !genres.isEmpty {
          ScrollView(.horizontal) {
            HStack {
              genreChip("All", value: "")
              ForEach(genres, id: \.self) { genreChip($0, value: $0) }
            }
          }.scrollIndicators(.hidden).accessibilityLabel("Genres")
        }
        GeometryReader { viewport in
          Color.clear.overlay(alignment: .leading) {
            HStack(spacing: 10) {
              ForEach(reel.indices, id: \.self) { index in
                let book = reel[index]
                let landed = index == (reel.count == 1 ? 0 : 24) && winner != nil && !reduce
                reelCover(book)
                  .frame(width: 92).scaleEffect(landed ? 1.12 : 1)
                  .shadow(color: landed ? accent : .clear, radius: 12)
              }
            }.fixedSize().offset(x: viewport.size.width / 2 - 46 - offset)
          }
          .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.19),
                                       .init(color: .black, location: 0.81), .init(color: .clear, location: 1)],
                               startPoint: .leading, endPoint: .trailing))
        }.frame(height: 168).accessibilityHidden(true)
        if let winner = result {
          VStack(spacing: 4) {
            Text(theme.prefs.shortTitles ? winner.shortTitle : winner.title).font(.headline)
            Text(winner.author).foregroundStyle(.secondary)
            if model.ownedBook(winner) != nil { InYourLibraryBadge() }
          }.multilineTextAlignment(.center)
        } else {
          Text(loading ? "Loading catalog …" : eligible.isEmpty ? "No matching titles" : "Shuffling …")
            .foregroundStyle(.secondary)
        }
        ViewThatFits(in: .horizontal) {
          HStack { mainActions }
          VStack { mainActions }
        }
        HStack { sideActions }
      }.padding(24)
    }
    .presentationDetents([.medium, .large])
    .onChange(of: genres) { if !genres.contains(genre) { genre = "" } }
    .task(id: [String(attempt), genre] + eligible.map(\.id)) { await spin() }
  }

  private func genreChip(_ label: String, value: String) -> some View {
    Button(label) { genre = value }
      .buttonStyle(.glass)
      .tint(genre == value ? accent : Color.primary)
      .accessibilityAddTraits(genre == value ? .isSelected : [])
  }

  @ViewBuilder private var mainActions: some View {
    Button("Shuffle again") { winner = nil; attempt += 1 }
      .buttonStyle(.glass).disabled(result == nil || eligible.count < 2)
    Button {
      guard let winner = result else { return }
      dismiss()
      detail(winner)
    } label: { Text("View details").foregroundStyle(.black) }
      .buttonStyle(.glassProminent).disabled(result == nil)
  }

  @ViewBuilder private var sideActions: some View {
    if let winner = result {
      WishlistButton(book: winner)
      if model.saved.state != nil {
        Button("Not interested", systemImage: "eye.slash") {
          Task { await model.saved.update(.hide(winner), model: model) }
        }.buttonStyle(.glass).disabled(model.saved.updating)
      }
    }
  }

  private func reelCover(_ book: Book) -> some View {
    CatalogCover(book: book, pixelLimit: 240)
      .overlay {
        if let image = images[book.id] {
          Color.clear.aspectRatio(book.kind == .audio ? 1 : 0.68, contentMode: .fit)
            .overlay { Image(uiImage: image).resizable().scaledToFill() }
            .clipShape(.rect(cornerRadius: 9))
        }
      }
  }

  private func spin() async {
    winner = nil
    reel = []
    images = [:]
    offset = 0
    let pool = eligible
    let fresh = pool.filter { !recent.contains($0.id) }
    let different = pool.filter { $0.id != recent.first }
    guard let chosen = (fresh.isEmpty ? (different.isEmpty ? pool : different) : fresh).randomElement()
    else { return }
    let others = pool.filter { $0.id != chosen.id }.shuffled()
    guard !reduce, !others.isEmpty else {
      reel = [chosen]
      images = [:]
      offset = 0
      land(chosen)
      return
    }
    let previews = others.count == 1 ? [chosen] + others : others
    let sequence = (0..<24).map { previews[$0 % previews.count] } + [chosen]
      + (24..<27).map { previews[$0 % previews.count] }
    let client = model.client
    let covers = model.covers
    let loaded = await withTaskGroup(of: (String, UIImage?).self) { group in
      for book in catalogUnique(sequence) {
        group.addTask {
          let image = try? await CatalogArtwork.image(book.cover, alternate: "", client: client, covers: covers, limit: 240)
          return (book.id, image)
        }
      }
      var loaded: [String: UIImage] = [:]
      for await (id, image) in group { loaded[id] = image }
      return loaded
    }
    guard !Task.isCancelled else { return }
    images = loaded
    reel = sequence
    offset = 0
    do {
      try await Task.sleep(for: .milliseconds(30))
      withAnimation(.timingCurve(0.12, 0.72, 0.24, 1, duration: 0.32)) {
        offset = step * 24
      }
      try await Task.sleep(for: .milliseconds(320))
      if theme.prefs.haptics { UISelectionFeedbackGenerator().selectionChanged() }
    } catch { return }
    land(chosen)
  }

  private func land(_ chosen: Book) {
    recent = Array(([chosen.id] + recent).prefix(10))
    withAnimation(reduce ? nil : .spring(duration: 0.36, bounce: 0.35)) { winner = chosen }
  }
}
