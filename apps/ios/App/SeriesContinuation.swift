import AIOBooksKit
import Foundation

extension AppModel {
  func nextInSeries(after item: LibraryItem) -> LibraryItem? {
    if let folderID = chapterFolders[item.id], let folder = mangaSeries.first(where: { $0.id == folderID }),
       let index = folder.chapters.firstIndex(of: item.id) {
      let later = Set(folder.chapters.dropFirst(index + 1))
      return seriesChapters(folder, availableOnly: offline).first {
        later.contains($0.id) && !MangaSeries.isRead(positions[$0.id])
      }
    }
    // In a folder of the reader's own the order of the folder counts.
    if let folder = mangaSeries.first(where: { $0.id == chapterFolders[item.id] }), folder.isTitleFolder {
      guard let index = folder.chapters.firstIndex(of: item.id) else { return nil }
      return folder.chapters.dropFirst(index + 1).compactMap { libraryByID[$0] }
        .first { !saved.isFinished($0) && (!offline || local($0.id) != nil) }
    }
    guard let series = Self.seriesInfo(item) else { return nil }
    return titles.compactMap { candidate -> (LibraryItem, Double)? in
      guard candidate.id != item.id, WorkKey.key(candidate) != WorkKey.key(item), candidate.kind == item.kind, !saved.isFinished(candidate),
        (!offline || local(candidate.id) != nil),
        let info = Self.seriesInfo(candidate), info.name == series.name, info.number > series.number
      else { return nil }
      return (candidate, info.number)
    }.min { $0.1 < $1.1 }?.0
  }

  func nextCatalogInSeries(after item: LibraryItem) async -> Book? {
    guard !offline, chapterFolders[item.id] == nil, let series = Self.seriesInfo(item),
          let author = item.author.split(separator: ",").first,
          let response = try? await client.author(name: String(author), language: item.language, kind: item.kind)
    else { return nil }
    return response.books.filter { entry in
      guard let name = entry.series, let number = entry.number else { return false }
      return SavedLibrary.normalized(name) == series.name && number > series.number
        && entry.book.kind == item.kind && ownedBook(entry.book) == nil
    }.min { ($0.number ?? .infinity) < ($1.number ?? .infinity) }?.book
  }

  static func seriesInfo(_ item: LibraryItem) -> (name: String, number: Double)? {
    let facet = item.facets["series"] ?? ""
    let words = #"(?i)[\s,:-]+(?:#\s*|(?:book|volume|vol\.?|part|band|bd\.?|teil|tome|issue)\s*)(\d+(?:\.\d+)?)\b"#
    // Comics often carry only the issue number at the end of the title.
    let trailing = #"\s+#?(\d{1,3})\s*(?:\(\d{4}\))?$"#
    for input in [facet, item.title] {
      guard let match = input.range(of: words, options: .regularExpression)
              ?? (item.kind == .comic ? input.range(of: trailing, options: .regularExpression) : nil),
            let value = input[match].range(of: #"\d+(?:\.\d+)?"#, options: .regularExpression),
            let number = Double(input[value]) else { continue }
      let name = input == item.title && !facet.isEmpty ? facet : String(input[..<match.lowerBound])
      let trimmed = name.trimmingCharacters(in: CharacterSet.whitespaces.union(.punctuationCharacters))
      if !trimmed.isEmpty { return (SavedLibrary.normalized(trimmed), number) }
    }
    return nil
  }
}
