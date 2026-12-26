import AIOBooksKit
import SwiftUI

struct LibrarySourcesSheet: View {
  let pick: LibraryStreamPick
  @Environment(AppModel.self) private var model
  @Environment(Theme.self) private var theme
  @Environment(\.dismiss) private var dismiss
  @State private var book: Book?
  @State private var error: String?
  @State private var autoTried = false

  var body: some View {
    NavigationStack {
      Group {
        if let book {
          SourcesView(book: book)
        } else if let error {
          ContentUnavailableView(error, systemImage: "exclamationmark.triangle")
        } else {
          ProgressView("Looking up sources…")
        }
      }
      .navigationTitle(pick.item.title)
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Close") { dismiss() }
        }
      }
    }
    .task { await load() }
    .onChange(of: model.router.media != nil) { _, playing in
      if playing { dismiss() }
    }
  }

  private func load() async {
    do {
      let found = try await model.client.libraryCatalog(itemID: pick.item.id, language: theme.language, fallback: theme.languageFallback).book
      guard let found else { throw ClientError.invalidResponse }
      book = found
      if theme.prefs.autoPickSource, !autoTried {
        autoTried = true
        let started = await model.catalog.play(found, language: theme.language, model: model)
        if started { autoTried = false }
      }
    } catch {
      if !model.expired(error) { self.error = errorMessage(error) }
    }
  }
}
