import AIOBooksKit
import SwiftUI

struct AuthorView: View {
  let name: String
  var seed: Book? = nil
  @Environment(AppModel.self) private var model
  @Environment(Theme.self) private var theme
  @State private var response: AuthorCatalog?
  @State private var state = CatalogLoad<[Book]>.loading
  @State private var sort = "Popular"
  @State private var dates = false
  @State private var retry = 0

  private var owned: [LibraryItem] {
    let key = SavedLibrary.normalized(name)
    return model.library.filter { item in
      item.author.split(separator: ",").contains { SavedLibrary.normalized(String($0)) == key }
    }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
  }

  private var entries: [AuthorCatalog.Entry] {
    let books = response?.books ?? []
    switch sort {
    case "Newest": return books.sorted { ($0.released ?? "", $0.votes) > ($1.released ?? "", $1.votes) }
    case "Series":
      return books.sorted {
        ($0.series == nil ? 1 : 0, $0.series ?? "", $0.number ?? .infinity, -$0.votes)
          < ($1.series == nil ? 1 : 0, $1.series ?? "", $1.number ?? .infinity, -$1.votes)
      }
    default: return books
    }
  }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 20) {
        HStack {
          Text(response?.name ?? name).font(.bookHeading).accessibilityAddTraits(.isHeader)
          Spacer()
          FollowAuthorButton(name: name)
        }
        if !owned.isEmpty {
          LibraryTitleRail(title: "In your library", items: owned, source: "author/" + name)
        }
        Picker("Sort", selection: $sort) {
          ForEach(["Popular", "Newest", "Series"], id: \.self) { Text($0) }
        }.pickerStyle(.segmented)
        Toggle("Release dates", isOn: $dates)
        switch state {
        case .loading: ProgressView("Loading books")
        case .failed(let reason): ErrorView(message: reason) { retry += 1 }
        case .value(let fallback):
          if entries.isEmpty && fallback.isEmpty {
            ContentUnavailableView("No titles found", systemImage: "books.vertical")
          } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 135), spacing: 16, alignment: .top)], spacing: 20) {
              ForEach(entries) { entry in
                tile(entry.book, released: entry.released, series: entry.series, number: entry.number)
              }
              ForEach(fallback, id: \.id) { tile($0, released: nil, series: nil, number: nil) }
            }
          }
        }
      }.padding().frame(maxWidth: 1050).frame(maxWidth: .infinity)
    }.livingCanvas().navigationTitle("Author").navigationBarTitleDisplayMode(.inline)
      .task(id: retry) { await load() }
  }

  private func tile(_ book: Book, released: String?, series: String?, number: Double?) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      CatalogTile(book: book, source: "author/catalog/" + book.id, shortTitle: true, showsOwnership: true)
        .overlay(alignment: .topLeading) {
          if dates, let released, !released.isEmpty {
            Text(released).font(.caption2.weight(.semibold)).padding(5)
              .background(.black.opacity(0.82), in: .rect(cornerRadius: 5)).padding(5)
              .accessibilityLabel("Released " + released)
          }
        }
      if sort == "Series", let series, !series.isEmpty {
        Text(series + (number.map { " #" + $0.formatted() } ?? "")).font(.caption2).foregroundStyle(.secondary)
      }
    }
  }

  private func load() async {
    state = .loading
    guard !model.offline else { state = .value([]); return }
    do {
      response = try await model.client.author(name: name, language: theme.prefs.discoveryLanguage)
      state = .value([])
    } catch ClientError.http(404, _) {
      let books = (try? await model.catalog.search(name, kind: .audio, client: model.client)) ?? []
      let matches = catalogUnique(([seed].compactMap { $0 }) + books.filter {
        $0.author.localizedCaseInsensitiveContains(name) || $0.authorNames.contains(name)
      })
      if !Task.isCancelled { state = .value(matches) }
    } catch {
      if !Task.isCancelled { state = .failed(errorMessage(error)) }
    }
  }
}
