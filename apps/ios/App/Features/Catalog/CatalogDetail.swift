import AIOBooksKit
import SwiftUI

struct DetailView: View {
  let book: Book
  var chapter = ""
  @Environment(AppModel.self) private var model
  @Environment(Theme.self) private var theme
  @Environment(\.reducedMotion) private var reduce
  @Environment(\.adaptiveLayout) private var viewport
  @Environment(\.dynamicTypeSize) private var type
  @State private var club: ClubTitle?
  @State private var enriched: Book?
  @State private var lookedUp = false
  @State private var palette: [CatalogCoverColor] = []
  @State private var review: CatalogReviewRequest?
  @State private var returnFocus: String?
  @State private var actions = LibraryActionState()
  @State private var pickingSources = false

  var body: some View {
    let details = enriched ?? book
    ScrollViewReader { proxy in
      ScrollView {
        let wide = viewport.isWide && !type.isAccessibilitySize
        let layout = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: 24))
          : AnyLayout(VStackLayout(alignment: .leading, spacing: 24))
        layout {
          hero(details, wide: wide, proxy: proxy).frame(width: wide ? min(330, viewport.size.width * 0.39) : nil)
          VStack(alignment: .leading, spacing: 24) {
            if let owned = model.ownedBook(details), owned.kind == details.kind {
              VersionsSection(item: owned, actions: actions)
            }
            if wide { sourcePanel(proxy) }
            ExploreLinks(id: book.id, title: details.title, author: details.author, kind: details.kind,
                         series: catalogText(details.metadata["Series"]), subjects: details.subjects,
                         ready: lookedUp || !CatalogController.enriches(book))
            if !wide { sourcePanel(proxy) }
          }.frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(16).frame(maxWidth: 1050).frame(maxWidth: .infinity)
      }
      .task {
        // Straight to the releases of the chapter that was asked for.
        guard !chapter.isEmpty else { return }
        try? await Task.sleep(for: .milliseconds(450))
        proxy.scrollTo("catalog-source-heading", anchor: .top)
      }
    }
    .coordinateSpace(name: "detailScroll")
    .preference(key: ArtworkLight.self, value: palette.map(\.color))
    .livingCanvas()
    .navigationTitle(details.title)
    .navigationBarTitleDisplayMode(.inline)
    .sheet(item: $club) { ClubView(book: $0) }
    .sheet(isPresented: $pickingSources) {
      NavigationStack {
        SourcesView(book: book, chapter: chapter)
          .toolbar {
            ToolbarItem(placement: .cancellationAction) {
              Button("Close") { pickingSources = false }
            }
          }
      }
    }
    .onChange(of: model.router.media != nil) { _, playing in
      if playing { pickingSources = false }
    }
    .libraryActions(actions)
    .catalogReview($review, book: details, returnFocus: $returnFocus)
    .onAppear { model.category = book.kind }
    .task(id: book.id) {
      model.catalog.queueRating(book, priority: true, model: model)
      do {
        let detail = try await model.catalog.detail(book, client: model.client)
        try Task.checkCancellation()
        withAnimation(reduce ? nil : .easeInOut(duration: 0.22)) {
          enriched = detail
          lookedUp = true
        }
      } catch {
        if !model.expired(error), !Task.isCancelled { lookedUp = true }
      }
    }
  }

  private func sourcePanel(_ proxy: ScrollViewProxy) -> some View {
    CatalogSourcePanel(book: book, review: $review, returnFocus: returnFocus, chapter: chapter) {
      withAnimation(reduce ? nil : .smooth(duration: 0.35)) {
        proxy.scrollTo("catalog-source-heading", anchor: .top)
      }
    }.rise(3)
  }

  private func hero(_ details: Book, wide: Bool, proxy: ScrollViewProxy) -> some View {
    let colors = palette.isEmpty ? [theme.accent(book.kind)] : palette.map(\.color)
    return VStack(alignment: .leading, spacing: 18) {
      if wide {
        cover(details).frame(maxWidth: 200).frame(maxWidth: .infinity)
        heading(details)
        summary(details, proxy: proxy)
      } else {
        ViewThatFits(in: .horizontal) {
          HStack(alignment: .center, spacing: 28) {
            cover(details).frame(width: 206)
            heading(details).frame(minWidth: 230, alignment: .leading)
          }
          VStack(alignment: .leading, spacing: 17) {
            cover(details).frame(maxWidth: 226).frame(maxWidth: .infinity)
            heading(details)
          }
        }
        summary(details, proxy: proxy)
      }
    }
    .padding(20).frame(maxWidth: .infinity, alignment: .leading)
    .background {
      LinearGradient(colors: colors.map { $0.opacity(0.30) } + [.primary.opacity(0.035)],
                     startPoint: .topLeading, endPoint: .bottomTrailing)
    }
    .clipShape(.rect(cornerRadius: 22))
    .overlay { RoundedRectangle(cornerRadius: 22).strokeBorder(.white.opacity(0.14)) }
  }

  @ViewBuilder private func summary(_ details: Book, proxy: ScrollViewProxy) -> some View {
    Button {
      pickingSources = true
    } label: {
      Label(details.kind == .audio ? "Listen" : "Read",
            systemImage: details.kind == .audio ? "play.fill" : "book.fill")
        .font(.headline).foregroundStyle(.black).frame(maxWidth: .infinity, minHeight: 34)
    }
    .buttonStyle(.glassProminent).frame(maxWidth: 440)
    .disabled(model.offline)
    .accessibilityHint("Choose a source to stream")
    metadata(details).rise(2)
    Button("Book club", systemImage: "person.2") {
      club = ClubTitle(details.title, details.author, details.kind)
    }.buttonStyle(.glass)
    if let item = FormatHandoff.uniqueItem(title: details.title, author: details.author,
                                           kind: details.kind, in: model.titles) {
      SwitchFormatButton(item: item)
    }
  }

  private func cover(_ details: Book) -> some View {
    CatalogCover(book: details, alternate: book.cover, palette: { palette = $0 })
      .shadow(color: .black.opacity(0.45), radius: 8, y: 7)
      .driftingCover()
      .visualEffect { [reduce] view, proxy in
        let y = reduce ? 0 : proxy.frame(in: .named("detailScroll")).minY - 40
        let stretch = min(0.13, max(0, y) / 900)
        return view.scaleEffect(1 + stretch).offset(y: min(12, max(-15, -y * 0.2)))
      }
  }

  private func heading(_ details: Book) -> some View {
    let loading = !lookedUp && CatalogController.enriches(book)
    let year = catalogText(details.year).map { " · " + $0 } ?? ""
    return VStack(alignment: .leading, spacing: 8) {
      Text(CatalogKinds.singular(details.kind) + year)
        .font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
      Text(theme.prefs.shortTitles ? details.shortTitle : details.title).font(.bookHeading).accessibilityAddTraits(.isHeader)
      VStack(alignment: .leading, spacing: 8) {
        AuthorLink(name: details.author, loading: loading, kind: details.kind, seed: details)
        HStack(spacing: 8) {
          FollowAuthorButton(name: details.author)
          WishlistButton(book: book)
        }
      }
      let rating = model.catalog.rating(details)
      if let rating, let url = catalogURL(rating.url) {
        Link(destination: url) { CatalogRatingLabel(rating: rating) }
      } else {
        CatalogRatingLabel(rating: rating)
      }
      if let rating {
        let edition = [rating.title, rating.narrators].compactMap { $0 }.filter { !$0.isEmpty }
        if !edition.isEmpty {
          Text((edition + ["May refer to a different edition"]).joined(separator: " · "))
            .font(.caption).foregroundStyle(.secondary)
        }
      }
    }
    .rise(1)
  }

  private func metadata(_ details: Book) -> some View {
    let loading = !lookedUp && CatalogController.enriches(book)
    return VStack(alignment: .leading, spacing: 11) {
      CatalogDescription(text: details.description.isEmpty
        ? (loading ? "Loading description …" : "No description available.") : details.description)
      if !details.subjects.isEmpty {
        ScrollView(.horizontal) {
          HStack(spacing: 7) {
            ForEach(Array(details.subjects.prefix(5).enumerated()), id: \.offset) { _, subject in
              Text(subject).font(.caption.weight(.medium))
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(.primary.opacity(0.08), in: Capsule())
            }
          }
        }.scrollIndicators(.hidden)
      }
      if !details.metadata.isEmpty {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 7) {
          ForEach(details.metadata.keys.sorted(), id: \.self) { key in
            if let value = catalogText(details.metadata[key]) {
              GridRow {
                Text(key).foregroundStyle(.secondary)
                Text(value)
              }.accessibilityElement(children: .combine)
            }
          }
        }.font(.subheadline)
      }
      if let provider = details.metadataSource {
        if let url = catalogURL(details.seriesUrl) { Link(provider + " ↗", destination: url) }
        else { Text(provider).foregroundStyle(.secondary) }
      }
    }
  }
}

/// The web keeps long descriptions in a short box; here they collapse and expand in place.
struct CatalogDescription: View {
  let text: String
  @State private var expanded = false
  @Environment(\.reducedMotion) private var reduce

  /// Catalogs send blank lines that would use up the short version.
  private var paragraphs: [String] {
    text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
  }

  var body: some View {
    let paragraphs = paragraphs
    let text = paragraphs.joined(separator: "\n")
    VStack(alignment: .leading, spacing: 6) {
      Text(text).font(.body).lineLimit(expanded ? nil : 6)
      if text.count > 240 || paragraphs.count > 3 {
        Button(expanded ? "Show less" : "Show more") {
          withAnimation(reduce ? nil : .smooth) { expanded.toggle() }
        }.font(.subheadline.weight(.semibold))
      }
    }
  }
}

struct SourcesView: View {
  let book: Book
  var chapter = ""
  @Environment(\.canvasColor) private var canvas
  @Environment(\.reducedMotion) private var reduce
  @State private var review: CatalogReviewRequest?
  @State private var returnFocus: String?

  var body: some View {
    ScrollViewReader { proxy in
      ScrollView {
        CatalogSourcePanel(book: book, review: $review, returnFocus: returnFocus, chapter: chapter) {
          withAnimation(reduce ? nil : .smooth(duration: 0.35)) {
            proxy.scrollTo("catalog-source-heading", anchor: .top)
          }
        }
        .padding(20).frame(maxWidth: 1050).frame(maxWidth: .infinity)
      }
    }
    .background { canvas }
    .catalogReview($review, book: book, returnFocus: $returnFocus)
    .navigationTitle("Sources")
  }
}

extension View {
  func catalogReview(
    _ review: Binding<CatalogReviewRequest?>, book: Book, returnFocus: Binding<String?>
  ) -> some View {
    modifier(CatalogReviewPresentation(review: review, returnFocus: returnFocus, book: book))
  }
}

private struct CatalogReviewPresentation: ViewModifier {
  @Binding var review: CatalogReviewRequest?
  @Binding var returnFocus: String?
  let book: Book
  @Environment(AppModel.self) private var model
  @State private var origin: String?
  @State private var last: CatalogReviewRequest?
  @State private var covered = false
  @State private var again = false

  func body(content: Content) -> some View {
    content
      .pauseEffects(review != nil)
      .onChange(of: review?.origin) { _, current in
        if let current { origin = current; returnFocus = nil; last = review; covered = true }
      }
      // The title came into the library after the check: show the check again before a second try.
      .onChange(of: model.catalog.conflict) { _, release in
        guard let release, release == last?.release.id else { return }
        model.catalog.conflict = nil
        if covered { again = true } else { reviewAgain() }
      }
      .fullScreenCover(item: $review, onDismiss: {
        covered = false
        if again { reviewAgain() } else { returnFocus = origin }
      }) { request in
        ReviewView(book: book, release: request.release, request: request)
      }
  }

  private func reviewAgain() {
    again = false
    guard let last else { return }
    review = CatalogReviewRequest(release: last.release, isChapter: last.isChapter, language: last.language,
                                  origin: last.origin, another: true)
  }
}

struct CatalogSourcePanel: View {
  let book: Book
  @Binding var review: CatalogReviewRequest?
  let returnFocus: String?
  let scrollToSources: () -> Void

  init(book: Book, review: Binding<CatalogReviewRequest?>, returnFocus: String?, chapter: String = "",
       scrollToSources: @escaping () -> Void) {
    self.book = book
    _review = review
    self.returnFocus = returnFocus
    self.scrollToSources = scrollToSources
    _selectedChapter = State(initialValue: chapter)
  }

  private struct SearchKey: Equatable {
    let language: String
    let chapter: String
    let revision: Int
  }

  @Environment(AppModel.self) private var model
  @Environment(Theme.self) private var theme
  @Environment(\.reducedMotion) private var reduce
  @State private var state = CatalogSourceState()
  @State private var origin = ""
  @State private var format = ""
  @State private var quality = ""
  @State private var showUncertain = false
  @State private var selectedChapter: String
  @State private var reload = 0
  @State private var moreRequest: UUID?
  @AccessibilityFocusState private var accessibleRelease: String?
  @FocusState private var keyboardRelease: String?

  private var formats: [String] { options(\.format) }
  private var qualities: [String] { options(\.quality) }
  private var origins: [String] { options(\.origin) }
  private var trusted: Int { state.rows.count(where: \.trusted) }

  var body: some View {
    VStack(alignment: .leading, spacing: 15) {
      if book.kind == .manga {
        CatalogChaptersView(state: state, selected: selectedChapter,
                            accessibleRelease: $accessibleRelease, keyboardRelease: $keyboardRelease) { chapter in
          selectedChapter = chapter
          if !selectedChapter.isEmpty { scrollToSources() }
        } reviewSpecial: { row in
          openReview(row, origin: "chapter/" + row.id)
        }
      }
      ViewThatFits(in: .horizontal) {
        HStack { sourceHeading; Spacer(); rescan }
        VStack(alignment: .leading, spacing: 8) { sourceHeading; rescan }
      }.id("catalog-source-heading")
      filters
      let summary = ["\(trusted) potential " + (trusted == 1 ? "match" : "matches") + " · \(state.rows.count) total",
                     state.busy ? "Searching …" : ""] + state.warnings
      Text(summary.filter { !$0.isEmpty }.joined(separator: " · "))
        .font(.footnote).foregroundStyle(.secondary)
      if !model.catalog.opening.isEmpty {
        VStack(alignment: .leading, spacing: 8) {
          Text(model.catalog.opening).font(.subheadline.weight(.semibold))
          if let job = model.catalog.jobs.first(where: { $0.active && $0.stream == true }) {
            ProgressView(value: (job.progress ?? 0) / 100)
            Text(job.detail).font(.caption).foregroundStyle(.secondary)
          } else {
            ProgressView()
          }
        }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
          .background(.white.opacity(0.06), in: .rect(cornerRadius: 14))
      }
      releaseList
      if state.hasMore || state.loadingMore {
        Button("Load more chapters") { moreRequest = UUID() }
          .buttonStyle(.glass).disabled(state.busy)
      }
    }
    .task(id: SearchKey(language: theme.language, chapter: selectedChapter, revision: reload)) {
      moreRequest = nil
      await state.find(book: book, language: theme.language, chapter: selectedChapter, model: model)
      reconcileFilters(final: true)
    }
    .task(id: moreRequest) {
      guard moreRequest != nil else { return }
      await state.more(book: book, language: theme.language, chapter: selectedChapter, model: model)
    }
    .task(id: theme.language) {
      if book.kind == .manga { await state.browse(book: book, language: theme.language, model: model) }
    }
    .onChange(of: formats) { reconcileFilters(final: !state.searching) }
    .onChange(of: origins) { reconcileFilters(final: !state.searching) }
    .onChange(of: qualities) { reconcileFilters(final: !state.searching) }
    .onChange(of: returnFocus) { _, origin in
      guard let origin else {
        accessibleRelease = nil
        keyboardRelease = nil
        return
      }
      accessibleRelease = origin
      keyboardRelease = origin
    }
  }

  private var sourceHeading: some View {
    Text(selectedChapter.isEmpty ? "Sources" : "Sources · Chapter \(selectedChapter)").font(.shelfHeading).accessibilityAddTraits(.isHeader)
  }

  private var rescan: some View {
    Button("Search again", systemImage: "arrow.clockwise") {
      reload += 1
    }.buttonStyle(.glass).disabled(state.busy)
  }

  private var filters: some View {
    VStack(alignment: .leading, spacing: 6) {
      ViewThatFits(in: .horizontal) {
        HStack(spacing: 14) { filterMenus }
        VStack(alignment: .leading, spacing: 3) { filterMenus }
      }
      .pickerStyle(.menu)
      Toggle("Show uncertain matches", isOn: $showUncertain)
        .toggleStyle(.switch).font(.subheadline)
    }
    .padding(12)
    .background(.primary.opacity(0.055), in: .rect(cornerRadius: 14))
  }

  @ViewBuilder private var filterMenus: some View {
    filterField("Language") { CatalogLanguagePicker(title: "Language") }
    filterField("Source") {
      Picker("Source", selection: $origin) {
        Text("All sources").tag("")
        if !origin.isEmpty, !origins.contains(origin) { Text(origin).tag(origin) }
        ForEach(origins, id: \.self) { Text($0).tag($0) }
      }
    }
    filterField("Format") {
      Picker("Format", selection: $format) {
        Text("All formats").tag("")
        if state.searching, !format.isEmpty, !formats.contains(format) { Text(format).tag(format) }
        ForEach(formats, id: \.self) { Text($0).tag($0) }
      }
    }
    filterField("Quality") {
      Picker("Quality", selection: $quality) {
        Text("All quality levels").tag("")
        if state.searching, !quality.isEmpty, !qualities.contains(quality) { Text(quality).tag(quality) }
        ForEach(qualities, id: \.self) { Text($0).tag($0) }
      }
    }
  }

  private func filterField<Control: View>(_ title: String, @ViewBuilder control: () -> Control) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      Text(title).font(.caption).foregroundStyle(.secondary).accessibilityHidden(true)
      control().labelsHidden().accessibilityLabel(title)
    }.fixedSize(horizontal: true, vertical: false)
  }

  private var visibleRows: [CatalogReleaseRow] {
    let all = showUncertain || (!state.busy && trusted == 0)
    var rows = state.rows.filter {
      (all || $0.trusted) && (origin.isEmpty || $0.origin == origin) && (format.isEmpty || $0.format == format) && (quality.isEmpty || $0.quality == quality)
    }
    if let last = LastCatalogSource.load(account: model.accountID, catalogID: book.id),
       let index = rows.firstIndex(where: { $0.release.map(LastCatalogSource.fingerprint) == last }) {
      rows.insert(rows.remove(at: index), at: 0)
    }
    return rows
  }

  @ViewBuilder private var releaseList: some View {
    let rows = visibleRows
    if rows.isEmpty {
      if state.busy {
        ProgressView("Searching connected sources …")
      } else {
        Text(state.rows.isEmpty ? "No matching releases. Check your sources or try another search."
             : "Check filters or show uncertain matches.")
          .font(.subheadline).foregroundStyle(.secondary)
      }
    } else {
      LazyVStack(alignment: .leading, spacing: 10) {
        ForEach(rows) { row in releaseCard(row) }
      }
    }
  }

  // The whole card is the control, so there is no separate button to aim for.
  @ViewBuilder private func releaseCard(_ row: CatalogReleaseRow) -> some View {
    if let release = row.release {
      let busy = model.catalog.transferBusy(release)
      Button { openReview(row, origin: row.id) } label: {
        HStack(spacing: 12) {
          releaseText(row)
          Spacer(minLength: 0)
          if busy {
            ProgressView()
          } else {
            Image(systemName: book.kind == .audio ? "play.circle.fill" : "book.circle.fill")
              .font(.system(size: 34)).foregroundStyle(.tint).accessibilityHidden(true)
          }
        }
        .releaseCardShape()
      }
      .buttonStyle(.pressCard)
      .disabled(busy)
      .accessibilityHint(book.kind == .audio ? "Listen" : "Read")
      .accessibilityFocused($accessibleRelease, equals: row.id)
      .focused($keyboardRelease, equals: row.id)
    } else {
      releaseText(row).releaseCardShape()
    }
  }

  private func releaseText(_ row: CatalogReleaseRow) -> some View {
    VStack(alignment: .leading, spacing: 9) {
      HStack {
        Text(row.displayTitle).font(.headline)
        if let release = row.release,
           LastCatalogSource.load(account: model.accountID, catalogID: book.id) == LastCatalogSource.fingerprint(release) {
          Text("Last used").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
        }
      }
      if let description = row.release?.display?.description {
        Text(description).font(.caption).foregroundStyle(.secondary)
        if !["confirmed", "plausible", "title", "chapter"].contains(row.status) {
          Text(row.evidence).font(.caption.weight(.medium))
        }
      } else {
        Text(row.summary).font(.caption).foregroundStyle(.secondary)
        Text(row.evidence).font(.caption.weight(.medium))
      }
      if row.release?.display?.description == nil, let years = row.match?.sourceYears, !years.isEmpty {
        Text("Source year " + years.joined(separator: ", ")).font(.caption).foregroundStyle(.secondary)
      }
      if let release = row.release, model.catalog.transferBusy(release) {
        Text("Preparing stream…").font(.caption).foregroundStyle(.secondary)
      }
    }
    .multilineTextAlignment(.leading)
  }

  private func openReview(_ row: CatalogReleaseRow, origin: String) {
    guard let release = row.release else { return }
    var transaction = Transaction()
    transaction.disablesAnimations = reduce
    withTransaction(transaction) {
      review = .init(release: release, isChapter: row.isChapter,
                     language: row.isChapter ? release.lang ?? "" : theme.language, origin: origin)
    }
  }

  private func options(_ key: KeyPath<CatalogReleaseRow, String>) -> [String] {
    var seen = Set<String>()
    return state.rows.map { $0[keyPath: key] }.filter { !$0.isEmpty && seen.insert($0).inserted }
  }

  private func reconcileFilters(final: Bool) {
    guard final, !Task.isCancelled else { return }
    if !formats.contains(format) { format = "" }
    if !qualities.contains(quality) { quality = "" }
    if !origins.contains(origin) { origin = "" }
  }
}

private extension View {
  func releaseCardShape() -> some View {
    padding(14).frame(maxWidth: .infinity, alignment: .leading)
      .background(.primary.opacity(0.06), in: .rect(cornerRadius: 15))
      .contentShape(.rect(cornerRadius: 15))
  }
}

private struct PressCardStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .scaleEffect(configuration.isPressed ? 0.98 : 1)
      .opacity(configuration.isPressed ? 0.8 : 1)
      .animation(.snappy(duration: 0.2), value: configuration.isPressed)
  }
}

private extension ButtonStyle where Self == PressCardStyle {
  static var pressCard: PressCardStyle { .init() }
}

private struct CatalogChaptersView: View {
  @Environment(\.accent) private var accent
  let state: CatalogSourceState
  let selected: String
  let accessibleRelease: AccessibilityFocusState<String?>.Binding
  let keyboardRelease: FocusState<String?>.Binding
  let pick: (String) -> Void
  let reviewSpecial: (CatalogReleaseRow) -> Void

  @Environment(AppModel.self) private var model
  @State private var newest = false

  var body: some View {
    let numbers = state.chapterNumbers(newest: newest)
    VStack(alignment: .leading, spacing: 11) {
      ViewThatFits(in: .horizontal) {
        HStack { heading; Spacer(); order }
        VStack(alignment: .leading) { heading; order }
      }
      if !numbers.isEmpty {
        SearchPicker(title: "Choose a chapter", options: numbers, selected: selected,
                     label: { "Chapter \($0)" },
                     note: { state.chapterMissing($0) ? "Not on your sources yet · searches the indexers" : "" },
                     pick: pick)
      }
      ForEach(state.specials) { row in
        if let release = row.release {
          Button {
            reviewSpecial(row)
          } label: {
            ViewThatFits(in: .horizontal) {
              HStack { Text(row.title); Spacer(); Text("Read") }
              VStack(alignment: .leading) { Text(row.title); Text("Read") }
            }
          }
          .buttonStyle(.glass)
          .disabled(model.catalog.transferBusy(release))
          .accessibilityFocused(accessibleRelease, equals: "chapter/" + row.id)
          .focused(keyboardRelease, equals: "chapter/" + row.id)
        }
      }
      if !numbers.isEmpty { Text("\(numbers.count) chapters").font(.footnote).foregroundStyle(.secondary) }
      if numbers.isEmpty && state.menuBusy && !state.menuSlow {
        ProgressView("Loading …").font(.footnote)
      } else if numbers.isEmpty {
        Text("No chapter list available yet.").font(.footnote).foregroundStyle(.secondary)
      }
      if !state.menuWarnings.isEmpty {
        Text("Unavailable: " + state.menuWarnings.joined(separator: ", "))
          .font(.footnote).foregroundStyle(.secondary)
      }
    }
  }

  private var heading: some View {
    Text("Chapters").font(.shelfHeading).accessibilityAddTraits(.isHeader)
  }

  private var order: some View {
    Button(newest ? "Newest first" : "Oldest first", systemImage: "arrow.up.arrow.down") {
      newest.toggle()
    }.buttonStyle(.glass)
  }
}
