import AIOBooksKit
import CoreSpotlight
import SwiftUI
import UniformTypeIdentifiers

@MainActor final class LibrarySpotlight {
  static let shared = LibrarySpotlight()
  private let domain = "aiobooks.library"

  struct Title: Equatable {
    let id: String
    let title: String
    let author: String
  }

  private var titles: [Title]?
  private var task: Task<Void, Never>?

  func waitForUpdate() async { await task?.value }

  func replace(with next: [Title]) {
    guard titles != next, CSSearchableIndex.isIndexingAvailable() else { return }
    titles = next
    task = Task { [previous = task] in
      await previous?.value
      guard titles == next else { return }
      do {
        let index = CSSearchableIndex.default()
        try await index.deleteSearchableItems(withDomainIdentifiers: [domain])
        guard titles == next, !next.isEmpty else { return }
        let items = next.map { title in
          let attributes = CSSearchableItemAttributeSet(contentType: .text)
          attributes.title = title.title
          attributes.contentDescription = title.author
          return CSSearchableItem(uniqueIdentifier: title.id, domainIdentifier: domain, attributeSet: attributes)
        }
        try await index.indexSearchableItems(items)
      } catch {
        if titles == next { titles = nil }
      }
    }
  }
}

extension AppModel {
  func indexSpotlight() {
    guard active, !needsSignIn else { return }
    let entries = titles.filter { chapterFolders[$0.id] == nil }.map { ($0.id, $0.title, $0.author) }
      + mangaSeries.map { ($0.id, $0.title, $0.author) }
    LibrarySpotlight.shared.replace(with: entries.filter { !$0.1.isEmpty }.map {
      LibrarySpotlight.Title(id: ContinueWriter.token(account: accountID, id: $0.0), title: $0.1, author: $0.2)
    }.sorted { $0.id < $1.id })
  }

  func openSpotlight(_ token: String) -> Bool {
    guard active, !needsSignIn else { return false }
    let route: Route
    if let folder = mangaSeries.first(where: { ContinueWriter.token(account: accountID, id: $0.id) == token }) {
      route = .mangaSeries(folder.id)
    } else if let item = library.first(where: { ContinueWriter.token(account: accountID, id: $0.id) == token }) {
      route = .owned(item.id)
    } else { return false }
    router.media = nil
    router.showLibrary()
    router.push(route)
    return true
  }
}
