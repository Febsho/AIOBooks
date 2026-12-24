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
  /// The common 2:3 frame, for lists that mix audiobooks with other titles.
  var portrait = false

  @Environment(AppModel.self) private var model
  @Environment(\.dynamicTypeSize) private var type
  @State private var hovered = false

  var body: some View {
    Button {
      model.router.detail(book, source: source)
    } label: {
      VStack(alignment: .leading, spacing: 5) {
        CatalogCover(book: book, source: source, illuminate: illuminate, fixedRatio: portrait ? 2 / 3 : nil)
          .overlay(alignment: .topLeading) {
            if let rank {
              Text(rank.formatted()).font(.caption.bold().monospacedDigit())
                .padding(.horizontal, 8).padding(.vertical, 4)
                .foregroundStyle(.white).background(.black.opacity(0.75), in: Capsule())
                .padding(6).accessibilityLabel("Rank \(rank)")
            }
          }
        Text(shortTitle && theme.prefs.shortTitles ? book.shortTitle : book.title).font(.bookCaption)
          .lineLimit(2, reservesSpace: !type.isAccessibilitySize)
        Text(book.author.isEmpty ? "Unknown" : book.author)
          .font(.caption).foregroundStyle(.secondary).lineLimit(1)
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
  @Binding var kind: BookKind
  var includesAll = false
  var plural = false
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
      : includesAll || plural ? CatalogKinds.plural(category) : CatalogKinds.singular(category)
    return ChipButton(title: title, selected: category == kind) { kind = category }
      .onHover { if $0 { hover?(category) } }
  }
}

// Exact offsets are needed only when a button is pressed or votes reorder a list.
// Keep them out of SwiftUI observation during inertial scrolling.
private final class CatalogOffset {
  var value: CGFloat = 0
}

struct CatalogRail<Items: RandomAccessCollection, Content: View>: View where Items.Element: Identifiable, Items.Element.ID: Sendable {
  let items: Items
  let title: String
  var total: Int? = nil
  /// The entry to show first.
  var start: Items.Element.ID? = nil
  var viewAll: (() -> Void)? = nil
  var nearEnd: (() -> Void)? = nil
  @ViewBuilder let content: (Items.Element) -> Content

  private struct Metrics: Equatable {
    var offset: CGFloat = 0
    var width: CGFloat = 0
    var content: CGFloat = 0
  }

  @Environment(\.reducedMotion) private var reduce
  @Environment(\.horizontalSizeClass) private var sizeClass
  @State private var position = ScrollPosition()
  @State private var offset = CatalogOffset()
  @State private var width: CGFloat = 0
  @State private var overflowing = false
  @State private var atStart = true
  @State private var atEnd = true

  var body: some View {
    VStack(alignment: .leading, spacing: 9) {
      HStack {
        ShelfHeading(title, note: total.map(catalogCount) ?? "", action: viewAll)
        // Touch scrolls the row; the buttons help with a pointer on wide screens.
        if sizeClass == .regular, overflowing { Spacer(minLength: 0); arrows }
      }
      ScrollView(.horizontal) {
        LazyHStack(alignment: .top, spacing: 14) {
          ForEach(items) { item in
            // The first tiles set the height of the row. A taller one must not squeeze its cover to fit.
            content(item).fixedSize(horizontal: false, vertical: true).id(item.id).scrollTransition(.interactive, axis: .horizontal) { [reduce] view, phase in
              // Only the light changes: a scaled tile looks like a smaller cover.
              view.opacity(reduce || phase.isIdentity ? 1 : 0.84)
            }
          }
        }
        .padding(.vertical, 6).scrollTargetLayout()
      }
      .scrollIndicators(.hidden).scrollClipDisabled()
      .scrollPosition($position)
      .onAppear { if let start { position.scrollTo(id: start, anchor: .leading) } }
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

  private var arrows: some View {
    GlassEffectContainer(spacing: 8) {
      HStack(spacing: 8) {
        arrow("Back", icon: "chevron.backward", direction: -1).disabled(atStart)
        arrow("Next", icon: "chevron.forward", direction: 1).disabled(atEnd)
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
  @Environment(\.adaptiveLayout) private var layout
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
        .frame(width: layout.coverWidth(width, maximum: 230))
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
  @Environment(\.adaptiveLayout) private var layout
  @ScaledMetric(relativeTo: .body) private var minWidth = 128.0

  var body: some View {
    LazyVGrid(columns: layout.coverColumns(minWidth * (usesCoverSize ? theme.prefs.coverScale : 1)),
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
