import AIOBooksKit
import SwiftUI

/// A large picture of the chart leader over rows of covers, as streaming services do it.
struct TVDiscoveryView: View {
  @Environment(TVStore.self) private var store
  @State private var kind = BookKind.audio

  private var groups: [CatalogGroup]? { store.catalog[kind] }

  private var chart: [Book] {
    let groups = groups ?? []
    let group = ["Top 10", "Most Popular", "Trending", "Popular"].lazy.compactMap { prefix in
      groups.first { $0.title.hasPrefix(prefix) }
    }.first ?? groups.first
    var seen = Set<String>()
    return Array((group?.items ?? []).filter { seen.insert($0.id).inserted }.prefix(10))
  }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 30) {
        Picker("Format", selection: $kind) {
          Text("Audiobooks").tag(BookKind.audio)
          Text("Books").tag(BookKind.ebook)
          Text("Comics").tag(BookKind.comic)
          Text("Manga").tag(BookKind.manga)
        }
        .pickerStyle(.segmented)
        if let first = chart.first {
          TVBillboard(book: first).id(first.id)
        }
        if chart.count >= 5 {
          TVRow(title: "Top \(chart.count) today") {
            ForEach(Array(chart.enumerated()), id: \.element.id) { index, book in
              TVBookCard(book: book, rank: index + 1)
            }
          }
        }
        if let groups {
          ForEach(Array(groups.enumerated()), id: \.offset) { _, group in
            TVRow(title: group.title) {
              ForEach(Array(group.items.prefix(30).enumerated()), id: \.offset) { TVBookCard(book: $1) }
            }
          }
          if groups.isEmpty {
            Button("The catalog is unavailable. Try again.") { Task { await store.load(kind) } }
          }
        } else {
          ProgressView().frame(maxWidth: .infinity, minHeight: 400)
        }
      }
    }
    .background { TVCanvas() }
    .task(id: kind) { if store.catalog[kind]?.isEmpty ?? true { await store.load(kind) } }
  }
}

private struct TVBillboard: View {
  let book: Book
  @Environment(TVStore.self) private var store
  @State private var backdrop: UIImage?

  var body: some View {
    HStack(spacing: 60) {
      VStack(alignment: .leading, spacing: 20) {
        Text("#1 today").font(.headline).foregroundStyle(.orange)
        Text(book.shortTitle).font(.system(size: 60, weight: .bold, design: .serif)).lineLimit(2)
        Text(book.author).font(.title3).foregroundStyle(.secondary)
        if !book.description.isEmpty {
          Text(book.description).font(.callout).lineLimit(3).foregroundStyle(.secondary)
        }
        NavigationLink {
          TVDetailView(book: book)
        } label: {
          Label(book.kind == .audio ? "Listen" : "Read", systemImage: book.kind == .audio ? "play.fill" : "book.fill")
            .padding(.horizontal, 30)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      TVCover(path: book.cover, title: book.title, ratio: book.kind.tvRatio).frame(height: 420)
        .shadow(radius: 30, y: 16)
    }
    .padding(50)
    .background {
      // The picture lies over a clear shape, so filling it cannot make the card larger.
      Color.clear
        .overlay {
          if let backdrop {
            Image(uiImage: backdrop).resizable().scaledToFill().blur(radius: 60)
          }
        }
        .overlay {
          LinearGradient(colors: [.black.opacity(0.85), .black.opacity(0.35)], startPoint: .leading, endPoint: .trailing)
        }
        .clipShape(.rect(cornerRadius: 36))
    }
    .focusSection()
    .task {
      guard let client = store.client else { return }
      backdrop = await TVImages.image(book.cover, client: client)
    }
  }
}

struct TVSearchView: View {
  @Environment(TVStore.self) private var store
  @State private var query = ""
  @State private var books: [Book] = []
  @State private var searching = false

  var body: some View {
    ScrollView {
      LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 40, alignment: .top)], spacing: 50) {
        ForEach(Array(books.enumerated()), id: \.offset) { TVBookCard(book: $1) }
      }
      if searching { ProgressView() }
      else if books.isEmpty && query.count >= 2 { Text("No titles found.").foregroundStyle(.secondary) }
    }
    .searchable(text: $query, prompt: "Title or author")
    .task(id: query) {
      let wanted = query.trimmingCharacters(in: .whitespaces)
      guard wanted.count >= 2, let client = store.client else { books = []; return }
      do {
        try await Task.sleep(for: .milliseconds(600))
        searching = true
        defer { searching = false }
        var seen = Set<String>()
        books = try await client.catalog(query: wanted).groups.flatMap(\.items).filter { seen.insert($0.id).inserted }
      } catch { store.report(error) }
    }
  }
}
