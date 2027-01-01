import AIOBooksKit
import SwiftUI

struct SearchView: View {
  private struct Request: Equatable {
    let query: String
    let submission: Int
  }

  @Environment(AppModel.self) private var model
  @Environment(Theme.self) private var theme
  @AppStorage("aio.recentSearches") private var recentJSON = "[]"
  @State private var suggestions: CatalogLoad<[Book]> = .loading
  @State private var retrySuggestions = 0
  @State private var position = ScrollPosition()
  @State private var query = ""
  @State private var kind = CatalogCategoryChips.allKinds
  @State private var results: [BookKind: CatalogLoad<[Book]>] = [:]
  @State private var limits: [BookKind: Int] = [:]
  @State private var submission = 0
  @State private var submittedQuery: String?
  @State private var activeQuery: String?
  @FocusState private var queryFocused: Bool

  /// Pages of the same stack need their own names for the cover transitions.
  private let source: String

  init(initialTitle: String = "") {
    source = "search/" + initialTitle
    let title = initialTitle.trimmingCharacters(in: .whitespacesAndNewlines)
    _query = State(initialValue: title)
    _submittedQuery = State(initialValue: title)
  }

  private var trimmed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

  private var recent: [String] {
    (try? JSONDecoder().decode([String].self, from: Data(recentJSON.utf8))) ?? []
  }

  var body: some View {
    @Bindable var theme = theme
    ScrollView {
      VStack(alignment: .leading, spacing: 20) {
        searchField
        HStack(spacing: 8) {
          CatalogCategoryChips(kind: $kind, includesAll: true)
          DiscoveryLanguageMenu(selection: $theme.prefs.searchLanguage)
        }
        if trimmed.isEmpty {
          idle
        } else if activeQuery == trimmed {
          ForEach(kind == CatalogCategoryChips.allKinds ? CatalogKinds.all : [kind], id: \.self) { category in
            section(category)
          }
        } else if trimmed.count >= 2 {
          CatalogShelfPlaceholder()
        } else {
          Text("Enter at least two characters to search.").foregroundStyle(.secondary)
        }
      }
      .padding(16).frame(maxWidth: 1050).frame(maxWidth: .infinity)
    }
    .scrollPosition($position)
    .livingCanvas()
    .scrollDismissesKeyboard(.interactively)
    .onAppear { setAccent() }
    .task(id: [kind.rawValue, String(retrySuggestions), String(trimmed.isEmpty)]) {
      if trimmed.isEmpty { await loadSuggestions() }
    }
    .onChange(of: kind) { setAccent() }
    .onChange(of: query) { if submittedQuery != trimmed { submittedQuery = nil } }
    .task(id: Request(query: trimmed, submission: submission)) {
      await load(trimmed, immediate: submittedQuery == trimmed)
    }
  }

  private var searchField: some View {
    HStack(spacing: 10) {
      Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
      TextField("Title or author", text: $query)
        .textFieldStyle(.plain).autocorrectionDisabled().submitLabel(.search)
        .focused($queryFocused)
        .onSubmit(submit)
      if !query.isEmpty {
        Button("Clear", systemImage: "xmark.circle.fill") {
          query = ""
          queryFocused = true
        }
        .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary)
        .frame(width: 44, height: 44).padding(.trailing, -14)
      }
    }
    .padding(.horizontal, 16).frame(minHeight: 48)
    .contentShape(Capsule())
    .onTapGesture { queryFocused = true }
    .glassEffect(.regular.interactive(), in: .capsule)
  }

  private func submit() {
    guard trimmed.count >= 2 else { return }
    queryFocused = false
    submittedQuery = trimmed
    let history = [trimmed] + recent.filter { $0.localizedCaseInsensitiveCompare(trimmed) != .orderedSame }
    if let data = try? JSONEncoder().encode(Array(history.prefix(8))) {
      recentJSON = String(decoding: data, as: UTF8.self)
    }
    submission += 1
  }

  private func setAccent() { model.category = kind == CatalogCategoryChips.allKinds ? .audio : kind }

  private func section(_ category: BookKind) -> some View {
    VStack(alignment: .leading, spacing: 12) {
      if case .value(let matches) = results[category], matches.contains(where: matchesLanguage) {
        let books = catalogUnique(matches.filter(matchesLanguage))
        ShelfHeading(CatalogKinds.plural(category), note: catalogCount(books.count)) {
          model.router.push(.titles(TitleList(title: CatalogKinds.plural(category), source: .books(books), kind: category)))
        }
      } else { ShelfHeading(CatalogKinds.plural(category)) }
      switch results[category] ?? .loading {
      case .loading:
        CatalogShelfPlaceholder()
      case .failed(let message):
        Text(message).foregroundStyle(.secondary)
        Button("Retry", action: submit).buttonStyle(.glass)
      case .value(let matches):
        let books = matches.filter(matchesLanguage)
        if books.isEmpty {
          Label("No matches in this category", systemImage: "magnifyingglass").foregroundStyle(.secondary)
        } else {
          let limit = limits[category] ?? 12
          let unique = catalogUnique(books)
          let rows = unique.prefix(limit).enumerated().map { CatalogBookEntry(book: $1, index: $0) }
          CatalogGrid(entries: rows, usesCoverSize: false) { row in
            CatalogTile(book: row.book, source: "\(source)/\(category.rawValue)/\(row.id)", illuminate: row.index == 0, showsOwnership: true)
          }
          if unique.count > limit {
            Button("Show more") { limits[category] = limit + 24 }.buttonStyle(.glass)
          }
        }
      }
    }
  }

  private var idle: some View {
    VStack(alignment: .leading, spacing: 24) {
      if !recent.isEmpty {
        VStack(alignment: .leading, spacing: 8) {
          HStack {
            Text("Recent searches").font(.shelfHeading).accessibilityAddTraits(.isHeader)
            Spacer()
            Button("Clear") { recentJSON = "[]" }.buttonStyle(.glass)
          }
          ForEach(recent, id: \.self) { title in
            Button {
              query = title
              submit()
            } label: {
              Label(title, systemImage: "clock").frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            }.buttonStyle(HomePressStyle())
          }
        }
      }
      switch suggestions {
      case .loading:
        CatalogShelfPlaceholder()
      case .failed(let message):
        ErrorView(message: message) { retrySuggestions += 1 }
      case .value(let books):
        let visible = books.filter(matchesLanguage)
        if visible.isEmpty {
          Label("Search for a title or author to get started", systemImage: "magnifyingglass")
            .foregroundStyle(.secondary)
        } else {
          SavedBookShelf(title: "Popular titles", books: Array(visible.prefix(12)), source: "search/popular", list: .books(visible))
        }
      }
    }
  }

  private func matchesLanguage(_ book: Book) -> Bool {
    let language = theme.prefs.searchLanguage
    return language.isEmpty || book.lang.isEmpty || book.lang == language
  }

  private func loadSuggestions() async {
    suggestions = .loading
    let category = kind == CatalogCategoryChips.allKinds ? BookKind.audio : kind
    do {
      let groups = try await model.catalog.groups(category, client: model.client)
      guard !Task.isCancelled else { return }
      let popular = groups.filter { ["Popular", "Top 10", "Most Popular"].contains($0.title) }
      suggestions = .value(catalogUnique((popular.isEmpty ? groups : popular).flatMap(\.items)))
    } catch {
      guard !Task.isCancelled else { return }
      model.expired(error)
      suggestions = .failed(errorMessage(error))
    }
  }

  private func load(_ text: String, immediate: Bool) async {
    if activeQuery == text, !results.isEmpty,
       results.values.allSatisfy({ if case .value = $0 { true } else { false } }) { return }
    if activeQuery != text { activeQuery = nil; results.removeAll(); limits.removeAll() }
    guard text.count >= 2 else { return }
    if !immediate {
      do { try await Task.sleep(for: .milliseconds(text.count == 2 ? 450 : 280)) } catch { return }
    }
    guard !Task.isCancelled, text == trimmed else { return }
    activeQuery = text
    await withTaskGroup(of: (BookKind, Result<[Book], Error>).self) { group in
      for category in CatalogKinds.all {
        if case .value = results[category] { continue }
        results[category] = .loading
        let catalog = model.catalog, client = model.client
        group.addTask {
          do { return (category, .success(try await catalog.search(text, kind: category, client: client))) }
          catch { return (category, .failure(error)) }
        }
      }
      for await (category, result) in group {
        if case .failure(let error) = result { model.expired(error) }
        guard !Task.isCancelled, text == trimmed else { continue }
        switch result {
        case .success(let books): results[category] = .value(books)
        case .failure(let error): results[category] = .failed(errorMessage(error))
        }
      }
    }
  }
}
