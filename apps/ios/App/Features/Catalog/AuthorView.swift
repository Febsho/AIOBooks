import AIOBooksKit
import SwiftUI

struct AuthorView: View {
  @Environment(\.adaptiveLayout) private var layout
  let page: AuthorPage
  @Environment(AppModel.self) private var model
  @Environment(Theme.self) private var theme
  @State private var kind: BookKind
  @State private var response: AuthorCatalog?
  @State private var state = CatalogLoad<[Book]>.loading
  @State private var sort = "Popular"
  @State private var dates = false
  @State private var retry = 0

  init(page: AuthorPage) {
    self.page = page
    _kind = State(initialValue: page.kind.flatMap { CatalogKinds.all.contains($0) ? $0 : nil } ?? .audio)
  }

  private var name: String { page.name }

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
        header
        LibraryTitleRail(title: "In your library", items: model.titles(by: name), source: "author/" + name,
                         list: .author(name))
        CatalogCategoryChips(kind: $kind, plural: true)
        HStack(spacing: 10) {
          Picker("Sort", selection: $sort) {
            ForEach(["Popular", "Newest", "Series"], id: \.self) { Text($0) }
          }.pickerStyle(.segmented)
          Button("Release dates", systemImage: dates ? "calendar.circle.fill" : "calendar") { dates.toggle() }
            .labelStyle(.iconOnly).buttonStyle(.glass).buttonBorderShape(.circle)
            .accessibilityAddTraits(dates ? .isSelected : [])
        }
        switch state {
        case .loading: CatalogShelfPlaceholder()
        case .failed(let reason): ErrorView(message: reason) { retry += 1 }
        case .value(let fallback):
          if entries.isEmpty && fallback.isEmpty {
            ContentUnavailableView {
              Label(model.offline ? "Connect to see the catalog" : "No \(CatalogKinds.plural(kind).lowercased()) found",
                    systemImage: model.offline ? "wifi.slash" : "books.vertical")
            } description: {
              if !model.offline { Text("Try another format above.") }
            }
          } else {
            LazyVGrid(columns: layout.coverColumns(135), spacing: 20) {
              ForEach(entries) { entry in
                tile(entry.book, released: entry.released, series: entry.series, number: entry.number)
              }
              ForEach(fallback, id: \.id) { tile($0, released: nil, series: nil, number: nil) }
            }
          }
        }
      }.padding(16).frame(maxWidth: 1050).frame(maxWidth: .infinity)
    }.livingCanvas().navigationTitle("Author").navigationBarTitleDisplayMode(.inline)
      .task(id: [String(retry), kind.rawValue, String(model.offline)]) { await load() }
  }

  private var header: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(alignment: .center, spacing: 14) {
        if let image = response?.about?.image, !image.isEmpty {
          CoverView(path: image, title: name, author: "", kind: .audio, pixelLimit: 320, fixedRatio: 1)
            .frame(width: 84, height: 84).clipShape(.circle)
        }
        Text(name).font(.bookHeading).minimumScaleFactor(0.7).accessibilityAddTraits(.isHeader)
        Spacer(minLength: 0)
      }
      if let about = response?.about {
        if !about.description.isEmpty { CatalogDescription(text: about.description) }
      }
      HStack(spacing: 10) {
        FollowAuthorButton(name: name)
        if let url = catalogURL(response?.about?.url) { Link("More about them ↗", destination: url).font(.subheadline) }
      }
    }
  }

  private func tile(_ book: Book, released: String?, series: String?, number: Double?) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      CatalogTile(book: book, source: "author/catalog/\(name)/" + book.id, shortTitle: true, showsOwnership: true)
        .overlay(alignment: .topLeading) {
          if dates, let released, !released.isEmpty {
            Text(released).font(.caption2.weight(.semibold)).foregroundStyle(.white).padding(5)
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
      let result = try await model.client.author(name: name, language: theme.prefs.discoveryLanguage, kind: kind)
      guard !Task.isCancelled else { return }
      response = result
      state = .value([])
    } catch ClientError.http(404, _) {
      let books = (try? await model.catalog.search(name, kind: kind, client: model.client)) ?? []
      let matches = catalogUnique(([page.seed].compactMap { $0 }.filter { $0.kind == kind }) + books.filter {
        $0.author.localizedCaseInsensitiveContains(name) || $0.authorNames.contains(name)
      })
      if !Task.isCancelled { response = nil; state = .value(matches) }
    } catch {
      if !Task.isCancelled { state = .failed(errorMessage(error)) }
    }
  }
}
