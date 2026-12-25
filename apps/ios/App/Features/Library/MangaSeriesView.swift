import AIOBooksKit
import SwiftUI

extension MangaSeries {
  func tile(added: Int64 = 0) -> LibraryItem {
    LibraryItem(id: id, title: title, author: author, kind: .manga, added: added,
                facets: ["series": title], cover: cover)
  }
}

extension AppModel {
  func seriesChapters(_ folder: MangaSeries, availableOnly: Bool = false) -> [LibraryItem] {
    return folder.chapters.compactMap { id in
      availableOnly && local(id) == nil ? nil : libraryByID[id]
    }
  }

  /// Manga chapters stand as their series, once, wherever single titles are listed.
  func grouped(_ items: [LibraryItem]) -> [LibraryItem] {
    var seen = Set<String>()
    return items.compactMap { item in
      let folder = chapterFolders[item.id].flatMap { id in mangaSeries.first { $0.id == id } }
      let shown = folder.map { $0.tile(added: item.added) } ?? item
      return seen.insert(shown.id).inserted ? shown : nil
    }
  }

  func continuation(in folder: MangaSeries, chapters: [LibraryItem]) -> LibraryItem? {
    guard let id = folder.continuation(positions: positions, available: Set(chapters.map(\.id))) else { return nil }
    return chapters.first { $0.id == id }
  }
}

struct MangaSeriesView: View {
  let id: String
  @Environment(AppModel.self) private var model
  @Environment(\.adaptiveLayout) private var viewport
  @Environment(\.dynamicTypeSize) private var type
  @State private var missing: MissingChapter?
  @State private var matching = false
  @State private var choosingCover = false
  @State private var confirmDelete = false
  @State private var deleting = false
  @State private var actions = LibraryActionState()
  @AppStorage("aio.seriesLargeCovers") private var largeCovers = false

  var body: some View {
    if let folder = model.mangaSeries.first(where: { $0.id == id }) {
      let chapters = model.seriesChapters(folder)
      let available = model.offline ? chapters.filter { model.local($0.id) != nil } : chapters
      let gaps = MangaSeries.gaps(in: chapters, known: model.downloads.gaps(for: id))
      let wide = viewport.isWide && !type.isAccessibilitySize
      let layout = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: 28))
        : AnyLayout(VStackLayout(alignment: .leading, spacing: 20))
      ScrollView {
        layout {
          header(folder, chapters: available, wide: wide)
            .frame(width: wide ? 225 : nil)
          VStack(alignment: .leading, spacing: 16) {
            HStack {
              Text(folder.isOwnFolder ? "Titles" : "Chapters").font(.shelfHeading).accessibilityAddTraits(.isHeader)
              Spacer()
              Button(largeCovers ? "Show as list" : "Show large covers",
                     systemImage: largeCovers ? "list.bullet" : "square.grid.2x2") { largeCovers.toggle() }
                .labelStyle(.iconOnly).buttonStyle(.glass)
            }
            if available.isEmpty { Text("No chapters downloaded to this device.").foregroundStyle(.secondary) }
            LazyVGrid(columns: largeCovers ? [GridItem(.adaptive(minimum: wide ? 170 : 150), alignment: .top)]
                      : wide ? [GridItem(.adaptive(minimum: 210, maximum: 310), alignment: .leading)]
                      : [GridItem(.flexible(), alignment: .leading)], spacing: 16) {
              ForEach(available) { chapter in
                LibraryTile(item: chapter, source: "series/" + chapter.id, list: !largeCovers)
                  .contextMenu { chapterMenu(chapter) }
              }
            }
            if !gaps.isEmpty && !folder.isOwnFolder {
              Text("Missing chapters").font(.shelfHeading).accessibilityAddTraits(.isHeader)
              SearchPicker(title: "Get a missing chapter · \(gaps.count)", options: gaps,
                           label: { "Chapter \($0)" }) { number in
                missing = MissingChapter(id: number)
              }.disabled(model.offline).frame(maxWidth: 440)
              if model.offline { Text("Connect to download missing chapters.").font(.footnote).foregroundStyle(.secondary) }
            }
          }.frame(maxWidth: .infinity, alignment: .leading)
        }.padding(16).frame(maxWidth: 1120).frame(maxWidth: .infinity)
      }
      // The page takes the colours of the series cover, like the page of a single title.
      .livingCanvas()
      .navigationTitle(folder.title).navigationBarTitleDisplayMode(.inline)
      .navigationSubtitle(model.offline ? "Offline" : "")
      .refreshable { await model.refreshLibrary(); await loadGaps() }
      .task(id: GapRequest(offline: model.offline, chapters: folder.chapters)) {
        if !folder.isOwnFolder { await loadGaps() }
      }
      .toolbar {
        Menu("More", systemImage: "ellipsis.circle") {
          if folder.isOwnFolder && !model.offline {
            Button("Rename folder", systemImage: "pencil") { actions.renaming = folder }
            Button("Remove folder", systemImage: "folder.badge.minus") {
              Task { await model.place(folder.chapters, inFolder: "") }
            }
          } else if !model.offline {
            Button("Series details", systemImage: "info.circle") { model.showSeriesDetails(folder) }
            Button("Choose series cover", systemImage: "photo") { choosingCover = true }
            if model.tracking.accounts["anilist"] != nil {
              Button("AniList match", systemImage: "link") { matching = true }
            }
          }
          Button(model.offline ? "Remove read downloads" : "Delete read chapters", systemImage: "trash", role: .destructive) {
            confirmDelete = true
          }.disabled(deleting || !available.contains { MangaSeries.isRead(model.positions[$0.id]) })
        }
      }
      .sheet(item: $missing) { chapter in SeriesGapView(seriesID: id, number: chapter.id) }
      .sheet(isPresented: $matching) { SeriesMatchView(folder: folder) }
      .sheet(isPresented: $choosingCover) { SeriesCoverView(folder: folder) }
      .alert(model.offline ? "Remove read downloads?" : "Delete read chapters?", isPresented: $confirmDelete) {
        Button(model.offline ? "Remove downloads" : "Delete", role: .destructive) {
          if model.offline {
            for chapter in chapters where MangaSeries.isRead(model.positions[chapter.id]) {
              model.removeDownload(chapter.id)
            }
          } else { Task { await deleteRead() } }
        }
        Button("Cancel", role: .cancel) {}
      } message: {
        Text(model.offline ? "Read chapters will be removed from this device." : "Read chapters and their offline files will be removed.")
      }
      .libraryActions(actions)
    } else {
      ContentUnavailableView("This series is no longer in your library", systemImage: "books.vertical")
    }
  }

  private struct MissingChapter: Identifiable { let id: String }
  private struct GapRequest: Equatable { let offline: Bool; let chapters: [String] }

  private func header(_ folder: MangaSeries, chapters: [LibraryItem], wide: Bool) -> some View {
    VStack(alignment: .leading, spacing: 12) {
      folder.tile().artwork("series/header/" + folder.id, illuminate: true).frame(width: wide ? 190 : 130)
      Text(folder.title).font(.bookHeading).accessibilityAddTraits(.isHeader)
      if !folder.author.isEmpty { Text(folder.author).foregroundStyle(.secondary) }
      let read = chapters.filter { MangaSeries.isRead(model.positions[$0.id]) }.count
      Text("\(read) of \(chapters.count) read").foregroundStyle(.secondary)
      if let chapter = model.continuation(in: folder, chapters: chapters) {
        Button("Continue reading", systemImage: "book") { model.open(chapter) }
          .buttonStyle(.glassProminent)
      }
    }.frame(maxWidth: .infinity, alignment: .leading)
  }

  @ViewBuilder private func chapterMenu(_ chapter: LibraryItem) -> some View {
    let read = MangaSeries.isRead(model.positions[chapter.id])
    Button(read ? "Mark unread" : "Mark read", systemImage: read ? "circle" : "checkmark.circle") {
      Task { await mark(chapter, read: !read) }
    }
    RatingMenu(item: chapter)
    FolderMenu(item: chapter, state: actions)
    if !model.offline {
      DownloadActions(item: chapter)
      Button("Reset chapter cover", systemImage: "arrow.counterclockwise") {
        Task { await model.setChapterCover(chapter, file: 0, page: nil) }
      }
      Button("Delete from library", systemImage: "trash", role: .destructive) { actions.deleting = chapter }
    } else if model.local(chapter.id) != nil {
      Button("Remove download", systemImage: "minus.circle") { model.removeDownload(chapter.id) }
    }
  }

  private func mark(_ chapter: LibraryItem, read: Bool) async {
    do {
      if read {
        var position = model.positions[chapter.id].flatMap { $0.reset == true ? nil : $0 } ?? Position()
        position.at = 0
        position.done = 1
        position.fileDone = false
        _ = try await model.progress.save(itemID: chapter.id, kind: chapter.kind, position: position)
      } else {
        try await model.progress.reset(itemID: chapter.id)
      }
      await model.refreshPositions()
      if !model.offline { try await model.syncPositions(pull: false) }
    } catch { model.report(error) }
  }

  private func loadGaps() async {
    guard !model.offline else { return }
    do {
      let gaps = try await model.client.seriesGaps(id: id).gaps
      guard model.active, !Task.isCancelled else { return }
      try model.downloads.cacheGaps(gaps, for: id)
    } catch { model.expired(error) }
  }

  private func deleteRead() async {
    guard !deleting else { return }
    deleting = true
    defer { deleting = false }
    do {
      try await model.syncPositions()
      let result = try await model.client.deleteReadChapters(id: id)
      guard model.active else { return }
      for chapter in result.deleted {
        model.removeDownload(chapter)
        model.replaceInCollections(chapter, with: [])
      }
      let deleted = Set(result.deleted)
      model.library.removeAll { deleted.contains($0.id) }
      try model.downloads.update(model.library, series: model.mangaSeries)
      await model.refreshLibrary()
      if !result.failed.isEmpty { model.failure = result.failed.values.sorted().joined(separator: "\n") }
    } catch { model.report(error) }
  }
}

private struct SeriesGapView: View {
  let seriesID: String
  let number: String
  @Environment(AppModel.self) private var model
  @Environment(Theme.self) private var theme
  @Environment(\.dismiss) private var dismiss
  @State private var found: SeriesChapterSearch?
  @State private var releases: [Release] = []
  @State private var warnings: [String] = []
  @State private var review: CatalogReviewRequest?
  @State private var returnFocus: String?
  @State private var message: String?
  @State private var busy = true
  @State private var offset = 0
  @State private var more = false

  var body: some View {
    NavigationStack {
      Group {
        if let found {
          List {
            ForEach(releases, id: \.id) { release in
              Button {
                review = CatalogReviewRequest(release: release, isChapter: true, language: theme.language, origin: release.id)
              } label: {
                VStack(alignment: .leading, spacing: 4) {
                  Text(release.title)
                  Text(CatalogReleaseRow(chapter: release).summary).font(.caption).foregroundStyle(.secondary)
                }
              }.disabled(model.catalog.transferBusy(release) || model.catalog.job(for: release)?.committed == true)
            }
            if more { Button("More releases") { Task { await load() } }.disabled(busy) }
            ForEach(warnings, id: \.self) { Text($0).font(.footnote).foregroundStyle(.secondary) }
            if let message { SettingsStatus(message: message, isError: false) }
            if busy { ProgressView("Finding chapter …") }
          }.catalogReview($review, book: found.book, returnFocus: $returnFocus)
        } else if let message {
          ErrorView(message: message) { Task { await load() } }
        } else {
          ProgressView("Finding chapter …")
        }
      }
      .navigationTitle("Download chapter \(number)").navigationBarTitleDisplayMode(.inline)
      .toolbar { Button("Close", systemImage: "xmark") { dismiss() } }
      .task { await load() }
    }
  }

  private func load() async {
    busy = true
    defer { busy = false }
    message = nil
    do {
      let search: SeriesChapterSearch
      if let found { search = found }
      else { search = try await model.client.findSeriesChapter(id: seriesID, number: number) }
      let response = try await model.client.chapters(id: search.book.id, language: theme.language,
                                                     offset: offset, selection: search.number)
      try Task.checkCancellation()
      found = search
      var seen = Set(releases.map(\.id))
      releases += response.rows.compactMap {
        if case .chapter(let release) = $0, seen.insert(release.id).inserted { return release }
        return nil
      }
      warnings = Array(Set(warnings + response.warnings)).sorted()
      offset += 100
      more = response.more && offset < 10000
      if releases.isEmpty && !more {
        message = response.configured ? "No releases found for this chapter." : "Connect a manga source to look for chapters."
      }
    } catch {
      if !Task.isCancelled, !model.expired(error) { message = errorMessage(error) }
    }
  }
}

private struct SeriesMatchView: View {
  let folder: MangaSeries
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @State private var match: SeriesTrackerMatch?
  @State private var query = ""
  @State private var results: [TrackerMatch] = []
  @State private var busy = false
  @State private var message: String?

  var body: some View {
    NavigationStack {
      Form {
        if let match {
          Section("Current match") {
            Text(match.match?.title ?? "No manual match")
          }
          if match.connected {
            Section {
              TextField("Series title", text: $query).submitLabel(.search)
                .onSubmit { Task { await search() } }
              Button("Search AniList") { Task { await search() } }
            }
            ForEach(results, id: \.id) { result in
              Button {
                Task { await link(result) }
              } label: {
                LabeledContent(result.title, value: result.detail)
              }
            }
          }
        }
        if busy { ProgressView() }
        if let message { Text(message).foregroundStyle(.secondary) }
      }.disabled(busy)
        .navigationTitle("AniList match")
        .toolbar { Button("Close", systemImage: "xmark") { dismiss() } }
        .task {
          query = folder.title
          busy = true
          defer { busy = false }
          do { match = try await model.client.seriesTrackerMatch(id: folder.id) }
          catch { show(error) }
        }
    }
  }

  private func search() async {
    guard !busy, !query.isEmpty else { return }
    busy = true
    defer { busy = false }
    do {
      results = try await model.client.searchSeriesTracker(id: folder.id, query: query).found
      message = results.isEmpty ? "No matches found." : nil
    } catch { show(error) }
  }

  private func link(_ result: TrackerMatch) async {
    guard !busy else { return }
    busy = true
    defer { busy = false }
    do {
      _ = try await model.client.linkTracker(.anilist, itemID: folder.id, id: result.id, title: result.title)
      dismiss()
    } catch { show(error) }
  }

  private func show(_ error: Error) {
    if !Task.isCancelled, !model.expired(error) { message = errorMessage(error) }
  }
}

private struct SeriesCoverView: View {
  let folder: MangaSeries
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @State private var candidates: [CoverCandidates.Candidate] = []
  @State private var busy = false
  @State private var message: String?

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          Button("Use automatic cover", systemImage: "arrow.counterclockwise") {
            Task { await choose(nil) }
          }.buttonStyle(.glass)
          if busy { ProgressView() }
          if let message {
            Text(message).foregroundStyle(.secondary)
            Button("Search again") { Task { await search() } }.buttonStyle(.glass)
          }
          LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), alignment: .top)], spacing: 16) {
            ForEach(candidates) { candidate in
              Button {
                Task { await choose(candidate.id) }
              } label: {
                VStack {
                  CoverView(path: candidate.cover, title: folder.title, author: folder.author, kind: .manga, pixelLimit: 390)
                  Text(candidate.provider).font(.caption)
                }
              }.buttonStyle(.plain)
            }
          }
        }.padding(16).disabled(busy)
      }
      .navigationTitle("Series cover")
      .toolbar { Button("Close", systemImage: "xmark") { dismiss() } }
      .task { await search() }
    }
  }

  private func search() async {
    guard !busy else { return }
    busy = true
    defer { busy = false }
    do {
      let result = try await model.client.seriesCoverCandidates(id: folder.id)
      candidates = result.candidates
      message = result.status == "searching" ? "Cover search is still running."
        : candidates.isEmpty ? "No matching covers found." : nil
    } catch { show(error) }
  }

  private func choose(_ candidate: String?) async {
    guard !busy else { return }
    busy = true
    defer { busy = false }
    do {
      _ = try await model.client.chooseSeriesCover(id: folder.id, candidate: candidate)
      await model.reloadCover(folder.cover)
      await model.refreshLibrary()
      dismiss()
    } catch { show(error) }
  }

  private func show(_ error: Error) {
    if !Task.isCancelled, !model.expired(error) { message = errorMessage(error) }
  }
}
