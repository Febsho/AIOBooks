import AIOBooksKit
import SwiftUI

/// What comes after a started title but is not in the library yet: tapping it opens its download page.
struct UpcomingRail: View {
  let heading: Bool
  @Environment(AppModel.self) private var model
  @Environment(\.adaptiveLayout) private var layout
  @ScaledMetric(relativeTo: .body) private var width = 118.0
  @State private var found: [Upcoming] = []

  private struct Upcoming: Identifiable {
    let id: String
    let title: String
    let note: String
    let cover: String
    let kind: BookKind
    var chapter: (series: String, number: String)?
    var book: Book?
  }

  var body: some View {
    let started = Array(model.continuing.prefix(6))
    VStack(alignment: .leading, spacing: 8) {
      if !found.isEmpty {
        if heading { Text("Next up").font(.title2.bold()).accessibilityAddTraits(.isHeader) }
        ScrollView(.horizontal) {
          LazyHStack(alignment: .top, spacing: 14) {
            ForEach(found) { next in
              Button { open(next) } label: {
                VStack(alignment: .leading, spacing: 4) {
                  CoverView(path: next.cover, title: next.title, author: "", kind: next.kind)
                    .overlay(alignment: .bottomTrailing) {
                      Image(systemName: "arrow.down.circle.fill").font(.title2).padding(6)
                        .symbolRenderingMode(.hierarchical).foregroundStyle(.white)
                    }
                  Text(next.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                  Text(next.note).font(.caption).foregroundStyle(.secondary)
                }.frame(width: layout.coverWidth(width, maximum: 200))
              }.buttonStyle(.plain)
            }
          }
        }.scrollIndicators(.hidden).scrollClipDisabled()
      }
    }
    .task(id: started.map(\.id) + [String(model.library.count), String(model.offline)]) {
      var list: [Upcoming] = []
      if !model.offline {
        for item in started {
          if let next = await upcoming(item), !list.contains(where: { $0.id == next.id }) { list.append(next) }
        }
      }
      if !Task.isCancelled { found = list }
    }
  }

  private func upcoming(_ item: LibraryItem) async -> Upcoming? {
    if let chapter = item.chapter {
      guard let current = chapter.number.flatMap(Double.init), current.isFinite, current < 100_000 else { return nil }
      let number = Int(current) + 1
      guard !model.library.contains(where: {
        $0.chapter?.id == chapter.id && $0.chapter?.number.flatMap(Double.init).map { Int($0) } == number
      }) else { return nil }
      return Upcoming(id: "\(chapter.id):\(number)", title: chapter.title, note: "Chapter \(number)", cover: item.cover,
                      kind: item.kind, chapter: (chapter.id, String(number)))
    }
    guard model.nextInSeries(after: item) == nil, let book = await model.nextCatalogInSeries(after: item) else { return nil }
    return Upcoming(id: book.id, title: book.title, note: "Not downloaded", cover: book.cover, kind: item.kind, book: book)
  }

  private func open(_ next: Upcoming) {
    if let book = next.book { model.router.detail(book); return }
    guard let chapter = next.chapter else { return }
    Task {
      do {
        let found = try await model.client.findSeriesChapter(id: chapter.series, number: chapter.number)
        model.router.detail(found.book, chapter: found.number)
      } catch { model.report(error) }
    }
  }
}
