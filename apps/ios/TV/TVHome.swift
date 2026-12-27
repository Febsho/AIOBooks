import AIOBooksKit
import SwiftUI

struct TVHomeView: View {
  @Environment(TVStore.self) private var store

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 30) {
        Text("Hello, \(store.username)").font(.title2.bold())
        let continuing = store.continuing
        if !continuing.isEmpty {
          TVRow(title: "Continue") {
            ForEach(continuing.prefix(20)) { TVItemCard(item: $0, width: 300) }
          }
        }
        if store.library.isEmpty {
          ContentUnavailableView("Your library is empty", systemImage: "books.vertical",
                                 description: Text("Find your first title under Discover."))
        } else {
          TVRow(title: "Recently added") {
            ForEach(store.recent.prefix(20)) { TVItemCard(item: $0) }
          }
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .background { TVCanvas(overview: true) }
    .task { await store.refresh() }
  }
}

struct TVLibraryView: View {
  @Environment(TVStore.self) private var store
  @State private var kind: BookKind?

  var body: some View {
    let items = store.recent.filter { kind == nil || $0.kind == kind }
    ScrollView {
      VStack(spacing: 40) {
        Picker("Format", selection: $kind) {
          Text("All").tag(BookKind?.none)
          Text("Audiobooks").tag(BookKind?.some(.audio))
          Text("Books").tag(BookKind?.some(.ebook))
          Text("Comics").tag(BookKind?.some(.comic))
          Text("Manga").tag(BookKind?.some(.manga))
        }
        .pickerStyle(.segmented)
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 240), spacing: 40, alignment: .top)], spacing: 50) {
          ForEach(items) { TVItemCard(item: $0) }
        }
        if items.isEmpty { Text("Nothing here yet.").foregroundStyle(.secondary) }
      }
    }
    .background { TVCanvas() }
    .task { await store.refresh() }
  }
}
