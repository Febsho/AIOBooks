import AIOBooksKit
import SwiftUI

struct SearchView: View {
  private struct Request: Equatable {
    let query: String
    let submission: Int
  }

  @Environment(AppModel.self) private var model
  @State private var position = ScrollPosition()
  @State private var query = ""
  @State private var kind = CatalogCategoryChips.allKinds
  @State private var results: [BookKind: CatalogLoad<[Book]>] = [:]
  @State private var limits: [BookKind: Int] = [:]
  @State private var submission = 0
  @State private var submittedQuery: String?
  @State private var activeQuery: String?
  @State private var focusedOnce = false
  @FocusState private var queryFocused: Bool

  init(initialTitle: String = "") {
    let title = initialTitle.trimmingCharacters(in: .whitespacesAndNewlines)
    _query = State(initialValue: title)
    _submittedQuery = State(initialValue: title)
    _focusedOnce = State(initialValue: !title.isEmpty)
  }

  private var trimmed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 20) {
        Text("Search titles").font(.bookHeading).accessibilityAddTraits(.isHeader)
        ViewThatFits(in: .horizontal) {
          HStack { searchField.frame(minWidth: 150); searchButton }
          VStack(alignment: .leading) { searchField; searchButton }
        }
        HStack {
          Text("Preferred source language").font(.subheadline)
          Spacer(minLength: 0)
          CatalogLanguagePicker(title: "Preferred source language").labelsHidden()
        }
        CatalogCategoryChips(kind: $kind, includesAll: true)
        if activeQuery == trimmed {
          ForEach(kind == CatalogCategoryChips.allKinds ? CatalogKinds.all : [kind], id: \.self) { category in
            section(category)
          }
        }
      }
      .padding(20).frame(maxWidth: 1050).frame(maxWidth: .infinity)
    }
    .scrollPosition($position)
    .livingCanvas()
    .onChange(of: model.router.searchVisit) {
      query = model.router.searchTitle.trimmingCharacters(in: .whitespacesAndNewlines)
      kind = CatalogCategoryChips.allKinds
      limits.removeAll()
      position.scrollTo(edge: .top)
      submit()
    }
    .scrollDismissesKeyboard(.interactively)
    .onAppear {
      if !focusedOnce { queryFocused = true; focusedOnce = true }
      setAccent()
    }
    .onChange(of: kind) { setAccent() }
    .onChange(of: query) { if submittedQuery != trimmed { submittedQuery = nil } }
    .task(id: Request(query: trimmed, submission: submission)) {
      await load(trimmed, immediate: submittedQuery == trimmed)
    }
  }

  private var searchField: some View {
    TextField("Title or author …", text: $query)
      .textFieldStyle(.roundedBorder).autocorrectionDisabled().submitLabel(.search)
      .focused($queryFocused)
      .onSubmit(submit)
  }

  private var searchButton: some View {
    Button("Search", action: submit).buttonStyle(.glassProminent).disabled(trimmed.count < 2)
  }

  private func submit() {
    guard trimmed.count >= 2 else { return }
    queryFocused = false
    submittedQuery = trimmed
    submission += 1
  }

  private func setAccent() { model.category = kind == CatalogCategoryChips.allKinds ? .audio : kind }

  private func section(_ category: BookKind) -> some View {
    VStack(alignment: .leading, spacing: 12) {
      Text(CatalogKinds.plural(category)).font(.shelfHeading).accessibilityAddTraits(.isHeader)
      switch results[category] ?? .loading {
      case .loading:
        ProgressView("Loading metadata …")
      case .failed(let message):
        Text(message).foregroundStyle(.secondary)
        Button("Retry", action: submit).buttonStyle(.glass)
      case .value(let books):
        if books.isEmpty {
          Text("No matches in this category.").foregroundStyle(.secondary)
        } else {
          let limit = limits[category] ?? 12
          let unique = catalogUnique(books)
          let rows = unique.prefix(limit).enumerated().map { CatalogBookEntry(book: $1, index: $0) }
          CatalogGrid(entries: rows) { row in
            CatalogTile(book: row.book, source: "search/\(category.rawValue)/\(row.id)", illuminate: row.index == 0)
          }
          if unique.count > limit {
            Button("Show more") { limits[category] = limit + 24 }.buttonStyle(.glass)
          }
        }
      }
    }
  }

  private func load(_ text: String, immediate: Bool) async {
    if activeQuery == text, !results.isEmpty,
       results.values.allSatisfy({ if case .value = $0 { true } else { false } }) { return }
    if activeQuery != text { activeQuery = nil; results.removeAll(); limits.removeAll() }
    guard text.count >= (immediate ? 2 : 3) else { return }
    if !immediate {
      do { try await Task.sleep(for: .milliseconds(750)) } catch { return }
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
        if case .failure(let error) = result, model.expired(error) { continue }
        guard !Task.isCancelled, text == trimmed else { continue }
        switch result {
        case .success(let books): results[category] = .value(books)
        case .failure(let error): results[category] = .failed(errorMessage(error))
        }
      }
    }
  }
}
