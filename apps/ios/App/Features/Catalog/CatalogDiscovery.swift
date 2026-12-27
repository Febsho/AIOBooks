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
  @State private var recent: [BookKind: [String]] = [:]
  @State private var random = false
  @Environment(Theme.self) private var theme
  private var language: String { theme.prefs.discoveryLanguage }

  fileprivate static let charts = ["Most Popular", "Trending", "Voices Around the World", "Top 10", "Popular"]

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
            CatalogHero(groups: groups, height: viewport.size.height,
                        wide: AdaptiveLayout(size: viewport.size).isWide, paused: random)
              .clipShape(.rect(cornerRadius: 28))
              .overlay { RoundedRectangle(cornerRadius: 28).strokeBorder(.white.opacity(0.12)) }
              .shadow(color: .black.opacity(0.35), radius: 18, y: 10)
              .padding(.horizontal, 16).frame(maxWidth: 1232).frame(maxWidth: .infinity)
              .id(kind)
              .transition(.opacity)
          }
          VStack(alignment: .leading, spacing: 26) {
            let hidden = Set(model.saved.state?.hidden.map(\.id) ?? [])
            SavedBookShelf(title: "New from your authors",
                           books: model.saved.followedNews.filter { allowed($0, hidden: hidden) },
                           source: "discovery/authors", list: .authorNews, showsOwnership: true)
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
                CatalogDiscoveryContent(kind: kind, groups: groups, votes: votes)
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
    .livingCanvas(paused: random)
    .toolbar {
      ToolbarItem(placement: .topBarLeading) {
        Button("Random", systemImage: "die.face.5") { random = true }.disabled(pool.isEmpty)
      }
    }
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
      if !Task.isCancelled, selected == kind {
        model.expired(error)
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
  @ScaledMetric(relativeTo: .body) private var cardWidth = 196.0

  var body: some View {
    let books = catalogUnique(groups.flatMap(\.items))
    let publishers = kind == .comic ? groups.filter { Self.publishers.contains($0.title) } : []
    LazyVStack(alignment: .leading, spacing: 27) {
      CatalogPicksRows(kind: kind, groups: groups)
      ShelfHeading("All " + CatalogKinds.plural(kind).lowercased(), note: catalogCount(books.count)) {
        open(CatalogKinds.plural(kind), books)
      }
      deck("Browse by Publisher", cards: publishers.map {
        Card(title: $0.title, books: $0.items, tally: "\($0.items.count) comics ↗")
      })
      deck("Curated Lists", cards: curated(books, publishers: publishers))
      deck("Community prompts", cards: promptCards(books))
      deck("Browse by genre", cards: genreCards())
      ForEach(Array(groups.enumerated()), id: \.offset) { index, group in
        CatalogShelf(group: group, source: "discovery/\(kind.rawValue)/shelf/\(index)", eager: index == 0) {
          open(group.title, group.items)
        }.rise(index)
      }
    }
    .task(id: kind) { await votes.load(kind, model: model) }
  }

  private func open(_ title: String, _ books: [Book], prompt: CatalogPrompt? = nil, offset: Int = 0) {
    model.router.push(.titles(TitleList(title: title, source: .books(books), prompt: prompt, promptOffset: offset,
                                        votes: prompt == nil ? nil : votes, kind: kind)))
  }

  @ViewBuilder private func deck(_ title: String, cards: [Card]) -> some View {
    if !cards.isEmpty {
      var seen = Set<String>()
      CatalogRail(items: cards.filter { seen.insert($0.id).inserted }, title: title) { card in
        Button {
          open(card.title, card.books, prompt: card.prompt, offset: card.offset)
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
      if group.title == "Most Popular · Apple Books" {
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
  @Environment(\.reducedMotion) private var reduce
  @Environment(\.effectsPaused) private var effectsPaused
  @Environment(\.scenePhase) private var phase
  @Environment(AppModel.self) private var model
  @Environment(Theme.self) private var theme
  @State private var selectedID: String?
  @State private var visible = false
  @State private var scrollPhase = ScrollPhase.idle
  @GestureState private var touching = false

  var body: some View {
    let ordered = DiscoveryView.charts.lazy.compactMap { prefix in
      groups.first { $0.title.hasPrefix(prefix) && !$0.items.isEmpty }
    }.first?.items ?? groups.first?.items ?? []
    let picks = Array(catalogUnique(ordered).prefix(8))
    let reduceMotion = reduce
    let selected = picks.firstIndex { $0.id == selectedID } ?? 0
    let playing = !reduce && !effectsPaused && visible && phase == .active && !paused && !touching && scrollPhase == .idle
    if !picks.isEmpty {
      let book = picks[selected]
      ZStack(alignment: .bottom) {
        ScrollView(.horizontal) {
          LazyHStack(spacing: 0) {
            ForEach(picks.indices, id: \.self) { index in
              let item = picks[index]
              CatalogHeroSlide(book: item, rank: index + 1, wide: wide, height: height,
                               playing: playing && index == selected, paged: picks.count > 1)
                .containerRelativeFrame(.horizontal)
                .scrollTransition(.interactive, axis: .horizontal) { slide, progress in
                  slide.opacity(reduceMotion ? 1 : 1 - abs(progress.value) * 0.35)
                }.id(item.id)
            }
          }.scrollTargetLayout()
        }
        .scrollIndicators(.hidden)
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: $selectedID, anchor: .center)
        .onScrollPhaseChange { _, phase in scrollPhase = phase }
        .simultaneousGesture(DragGesture(minimumDistance: 0).updating($touching) { _, flag, _ in flag = true })

        VStack(alignment: .leading, spacing: 2) {
        GlassEffectContainer {
          // On a phone, Details sits exactly in the middle and the bookmark beside it.
          HStack(spacing: 10) {
            // Play opens your own copy at once, and otherwise the page with its sources.
            Button {
              if let owned = model.ownedBook(book) { model.open(owned, source: "discovery/hero/" + book.id) }
              else { model.router.detail(book, source: "discovery/hero/" + book.id) }
            } label: {
              Label(book.kind == .audio ? "Play" : "Read", systemImage: book.kind == .audio ? "play.fill" : "book.fill")
                .frame(minWidth: 72).foregroundStyle(.black)
            }.buttonStyle(.glassProminent).tint(.white)
            Button {
              model.router.detail(book, source: "discovery/hero/" + book.id)
            } label: {
              Text("Details")
            }.buttonStyle(.glass)
            WishlistButton(book: book)
          }.frame(maxWidth: .infinity, alignment: wide ? .leading : .center)
        }.padding(.horizontal, wide ? 44 : 20)
        if picks.count > 1 {
          HStack(spacing: 0) {
            ForEach(picks.indices, id: \.self) { index in
              Button { select(picks[index].id) } label: {
                Capsule().fill(index == selected ? Color.white : .white.opacity(0.45))
                  .frame(width: index == selected ? 18 : 6, height: 6)
                  .frame(minWidth: 26, minHeight: 36).contentShape(Rectangle())
              }.buttonStyle(.plain)
                .accessibilityLabel("Show title \(index + 1) of \(picks.count)")
                .accessibilityAddTraits(index == selected ? .isSelected : [])
            }
          }.frame(maxWidth: .infinity)
        }
        }.padding(.bottom, picks.count > 1 ? 4 : 20)
      }
      .background {
        theme.accent(book.kind).opacity(0.16)
          .overlay(alignment: .bottom) {
            HeroAmbientColor(path: book.cover).id(book.cover).transition(.opacity)
          }
      }
      .onScrollVisibilityChange(threshold: 0.2) { visible = $0 }
      .task(id: [String(playing), book.id]) {
        guard playing, picks.count > 1 else { return }
        do { try await Task.sleep(for: .seconds(7)) } catch { return }
        select(picks[(selected + 1) % picks.count].id)
      }
      .onChange(of: picks.map(\.id)) { selectedID = picks.first?.id }
    }
  }

  private func select(_ id: String) {
    withAnimation(reduce ? nil : .spring(duration: 0.44, bounce: 0.15)) { selectedID = id }
  }
}

private struct HeroAmbientColor: View {
  let path: String
  @Environment(AppModel.self) private var model
  @Environment(\.reducedMotion) private var reduce
  @State private var color = Color.clear
  var body: some View {
    color.opacity(0.30).allowsHitTesting(false)
      .task(id: path) {
        guard let image = try? await CatalogArtwork.image(path, alternate: "", client: model.client, covers: model.covers, limit: 150),
              let first = await model.covers.palette(image: image).first, !Task.isCancelled else { return }
        withAnimation(reduce ? nil : .easeInOut(duration: 0.35)) { color = first.color }
      }
  }
}

private struct CatalogHeroSlide: View {
  let book: Book
  let rank: Int
  let wide: Bool
  let height: CGFloat
  let playing: Bool
  let paged: Bool
  @Environment(AppModel.self) private var model
  @Environment(Theme.self) private var theme
  @Environment(\.reducedMotion) private var reduce
  @Environment(\.dynamicTypeSize) private var type
  @State private var backdrop: UIImage?
  @State private var enriched: Book?
  @State private var driftStart: Date?
  @State private var driftElapsed: TimeInterval = 0
  private var source: String { "discovery/hero/" + book.id }

  private var horizontal: Bool { wide && !type.isAccessibilitySize }
  /// Every title gets the same height, so the buttons stay in place.
  private var slideHeight: CGFloat {
    horizontal ? min(560, max(280, height * 0.8)) : min(640, max(460, height * 0.82))
  }

  var body: some View {
    let layout = horizontal ? AnyLayout(HStackLayout(spacing: 34)) : AnyLayout(VStackLayout(spacing: 14))
    // The button and the page dots lie over the lower edge of the banner.
    let controls: CGFloat = paged ? 98 : 76
    layout {
      if !horizontal { cover }
      copy.padding(.bottom, horizontal ? controls : 0)
      if horizontal { cover.padding(.bottom, 26) }
    }
    .padding(.horizontal, horizontal ? 44 : 20).padding(.top, horizontal ? 26 : 22)
    .padding(.bottom, horizontal ? 0 : controls)
    .frame(height: type.isAccessibilitySize ? nil : slideHeight)
    .frame(maxWidth: .infinity)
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
          LinearGradient(colors: [.black.opacity(0.2), .black.opacity(0.55), .black.opacity(0.82)],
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

  // The cover takes all the height that the text leaves.
  @ViewBuilder private var cover: some View {
    let art = CatalogCover(book: book, source: source).shadow(color: .black.opacity(0.6), radius: 16, y: 10)
    if type.isAccessibilitySize { art.frame(maxWidth: 260) }
    else { art.frame(maxHeight: .infinity).layoutPriority(horizontal ? 1 : 0) }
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
      if !facts.isEmpty { Text(facts.joined(separator: " · ")).font(.subheadline).lineLimit(1) }
      if horizontal, slideHeight > 400, !info.description.isEmpty {
        Text(info.description).font(.subheadline).foregroundStyle(.white.opacity(0.85)).lineLimit(3)
          .fixedSize(horizontal: false, vertical: true)
      }

    }.fixedSize(horizontal: false, vertical: !horizontal)
      .frame(maxWidth: .infinity, maxHeight: horizontal ? .infinity : nil, alignment: .bottomLeading)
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
  @State private var ring: [Book] = []
  @State private var images: [String: UIImage] = [:]
  @State private var turn = 0.0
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
        TurningRing(count: ring.count, side: 176, position: turn) { index in
          ringCover(ring[index])
            .shadow(color: index == 0 && winner != nil && !reduce ? accent : .clear, radius: 12)
        }
        .frame(height: 200).frame(maxWidth: .infinity).accessibilityHidden(true)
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

  private func ringCover(_ book: Book) -> some View {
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
    ring = []
    images = [:]
    turn = 0
    let pool = eligible
    let fresh = pool.filter { !recent.contains($0.id) }
    let different = pool.filter { $0.id != recent.first }
    guard let chosen = (fresh.isEmpty ? (different.isEmpty ? pool : different) : fresh).randomElement()
    else { return }
    let others = pool.filter { $0.id != chosen.id }.shuffled()
    guard !reduce, !others.isEmpty else {
      ring = [chosen]
      land(chosen)
      return
    }
    let sequence = [chosen] + others.prefix(8)
    let client = model.client
    let covers = model.covers
    let loaded = await withTaskGroup(of: (String, UIImage?).self) { group in
      for book in sequence {
        group.addTask {
          let image = try? await CatalogArtwork.image(book.cover, alternate: "", client: client, covers: covers, limit: 360)
          return (book.id, image)
        }
      }
      var loaded: [String: UIImage] = [:]
      for await (id, image) in group { loaded[id] = image }
      return loaded
    }
    guard !Task.isCancelled else { return }
    images = loaded
    ring = Array(sequence)
    // Another cover starts in front, then the ring makes two full turns and stops at the chosen one.
    turn = Double(ring.count / 2)
    do {
      try await Task.sleep(for: .milliseconds(30))
      withAnimation(.timingCurve(0.15, 0.6, 0.25, 1, duration: 2)) { turn = Double(ring.count * 3) }
      try await Task.sleep(for: .seconds(2))
      if theme.prefs.haptics { UISelectionFeedbackGenerator().selectionChanged() }
    } catch { return }
    land(chosen)
  }

  private func land(_ chosen: Book) {
    recent = Array(([chosen.id] + recent).prefix(10))
    withAnimation(reduce ? nil : .spring(duration: 0.36, bounce: 0.35)) { winner = chosen }
  }
}
