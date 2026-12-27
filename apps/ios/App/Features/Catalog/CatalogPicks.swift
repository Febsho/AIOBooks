import AIOBooksKit
import SwiftUI

/// The first rows of a Discovery page: what you began, what fits you and the chart of the day.
struct CatalogPicksRows: View {
  let kind: BookKind
  let groups: [CatalogGroup]
  @Environment(AppModel.self) private var model

  var body: some View {
    LibraryTitleRail(title: "Continue", items: model.continuing.filter { $0.kind == kind },
                     source: "discovery/continue", list: .continuing)
    let forYou = forYou
    if forYou.count >= 4 {
      CatalogShelf(group: CatalogGroup(title: "For you", items: forYou), source: "discovery/foryou") {
        model.router.push(.titles(TitleList(title: "For you", source: .books(forYou), kind: kind)))
      }
    }
    let chart = chart
    if chart.count >= 5 { NumberedRail(books: chart) }
  }

  private var chart: [Book] {
    let group = ["Top 10", "Most Popular", "Trending", "Popular"].lazy.compactMap { prefix in
      groups.first { $0.title.hasPrefix(prefix) && !$0.items.isEmpty }
    }.first
    return Array(catalogUnique(group?.items ?? []).prefix(10))
  }

  /// Titles by authors you have or wished for, then titles in the same genres.
  private var forYou: [Book] {
    let wished = model.saved.state?.wishlist ?? []
    let authors = Set((model.titles.map(\.author) + wished.map(\.author)).filter { !$0.isEmpty }.map { $0.lowercased() })
    let genres = Set(wished.flatMap(\.subjects).map { $0.lowercased() })
    guard !authors.isEmpty || !genres.isEmpty else { return [] }
    let books = catalogUnique(groups.flatMap(\.items)).filter { model.ownedBook($0) == nil }
    let byAuthor = books.filter { authors.contains($0.author.lowercased()) }
    let byGenre = books.filter { book in
      !authors.contains(book.author.lowercased()) && book.subjects.contains { genres.contains($0.lowercased()) }
    }
    return Array((byAuthor + byGenre).prefix(24))
  }
}

/// The chart with a large number beside each cover.
private struct NumberedRail: View {
  let books: [Book]
  @Environment(AppModel.self) private var model
  @Environment(\.canvasColor) private var canvas
  @ScaledMetric(relativeTo: .body) private var width = 112.0

  private struct Entry: Identifiable {
    let rank: Int
    let book: Book
    var id: String { book.id }
  }

  var body: some View {
    let entries = books.enumerated().map { Entry(rank: $0.offset + 1, book: $0.element) }
    CatalogRail(items: entries, title: "Top \(books.count) today") { entry in
      Button {
        model.router.detail(entry.book, source: "discovery/top/" + entry.id)
      } label: {
        HStack(alignment: .bottom, spacing: -14) {
          Text("\(entry.rank)")
            .font(.system(size: 104, weight: .black, design: .rounded))
            .foregroundStyle(canvas)
            // A thin light edge around a dark number.
            .shadow(color: .white.opacity(0.7), radius: 0.5, x: 1.5)
            .shadow(color: .white.opacity(0.7), radius: 0.5, x: -1.5)
            .shadow(color: .white.opacity(0.7), radius: 0.5, y: -1.5)
            .fixedSize()
            .offset(y: 16)
          CatalogCover(book: entry.book, source: "discovery/top/" + entry.id, pixelLimit: 420)
            .frame(width: width)
        }
        .padding(.bottom, 14)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityLabel("Number \(entry.rank): \(entry.book.title)")
    }
  }
}
