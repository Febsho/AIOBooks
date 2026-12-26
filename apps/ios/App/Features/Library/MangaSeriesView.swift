import AIOBooksKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import UIKit

extension MangaSeries {
  func tile(added: Int64 = 0) -> LibraryItem {
    LibraryItem(id: id, title: title, author: author, kind: BookKind(rawValue: kind ?? "manga"), added: added,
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
      let gaps = folder.isTitleFolder ? [] : MangaSeries.gaps(in: chapters, known: model.downloads.gaps(for: id))
      let wide = viewport.isWide && !type.isAccessibilitySize
      let layout = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: 28))
        : AnyLayout(VStackLayout(alignment: .leading, spacing: 20))
      ScrollView {
        layout {
          header(folder, chapters: available, wide: wide)
            .frame(width: wide ? 225 : nil)
          VStack(alignment: .leading, spacing: 16) {
            HStack {
              Text(folder.isTitleFolder ? "Titles" : "Chapters").font(.shelfHeading).accessibilityAddTraits(.isHeader)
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
            if !gaps.isEmpty && !folder.isTitleFolder {
              Text("Missing chapters").font(.shelfHeading).accessibilityAddTraits(.isHeader)
              SearchPicker(title: "Get a missing chapter · \(gaps.count)", options: gaps,
                           label: { "Chapter \($0)" }) { number in
                Task { await findMissing(number) }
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
        if !folder.isTitleFolder { await loadGaps() }
      }
      .toolbar {
        Menu("More", systemImage: "ellipsis.circle") {
          if folder.isTitleFolder && !model.offline {
            Button("Choose series cover", systemImage: "photo") { choosingCover = true }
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

  private struct GapRequest: Equatable { let offline: Bool; let chapters: [String] }

  private func findMissing(_ number: String) async {
    do {
      let found = try await model.client.findSeriesChapter(id: id, number: number)
      model.router.detail(found.book, chapter: found.number)
    } catch { model.report(error) }
  }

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
      if chapter.kind == .manga {
        Button("Reset chapter cover", systemImage: "arrow.counterclockwise") {
          Task { await model.setChapterCover(chapter, file: 0, page: nil) }
        }
      }
      if let folder = model.mangaSeries.first(where: { $0.id == id }), folder.isTitleFolder,
         let index = folder.chapters.firstIndex(of: chapter.id) {
        if index > 0 {
          Button("Move up", systemImage: "arrow.up") { Task { await model.moveInFolder(folder, from: index, by: -1) } }
        }
        if index + 1 < folder.chapters.count {
          Button("Move down", systemImage: "arrow.down") { Task { await model.moveInFolder(folder, from: index, by: 1) } }
        }
        Button("Remove from folder", systemImage: "folder.badge.minus") {
          Task { await model.place([chapter.id], inFolder: "") }
        }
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
  @State private var importing = false
  @State private var message: String?

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          Button("Use automatic cover", systemImage: "arrow.counterclockwise") {
            Task { await choose(nil) }
          }.buttonStyle(.glass)
          Button("Choose a logo or picture", systemImage: "photo") { importing = true }
            .buttonStyle(.glass)
          if folder.isTitleFolder {
            Text("From a title in this folder").font(.shelfHeading)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), alignment: .top)], spacing: 16) {
              ForEach(model.seriesChapters(folder)) { title in
                Button {
                  Task { await chooseMember(title.id) }
                } label: {
                  VStack {
                    title.artwork("series-cover/" + title.id, pixelLimit: 390)
                    Text(title.title).font(.caption).lineLimit(2)
                  }
                }.buttonStyle(.plain)
              }
            }
          }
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
                  CoverView(path: candidate.cover, title: folder.title, author: folder.author,
                            kind: BookKind(rawValue: folder.kind ?? "manga"), pixelLimit: 390)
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
      .fileImporter(isPresented: $importing, allowedContentTypes: [.jpeg, .png, .webP]) { result in
        guard case .success(let url) = result else { return }
        Task { await upload(url) }
      }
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
    await save { try await model.client.chooseSeriesCover(id: folder.id, candidate: candidate) }
  }

  private func chooseMember(_ item: String) async {
    await save { try await model.client.chooseSeriesCover(id: folder.id, item: item) }
  }

  private func upload(_ url: URL) async {
    guard let encoded = await Task.detached(operation: { Self.compress(url) }).value else {
      message = "Choose a JPEG, PNG or WebP under 16 MB."
      return
    }
    await save { try await model.client.uploadSeriesCover(id: folder.id, image: encoded) }
  }

  private func save(_ work: () async throws -> Success) async {
    guard !busy else { return }
    busy = true
    defer { busy = false }
    do {
      _ = try await work()
      await model.reloadCover(folder.cover)
      await model.refreshLibrary()
      dismiss()
    } catch { show(error) }
  }

  private func show(_ error: Error) {
    if !Task.isCancelled, !model.expired(error) { message = errorMessage(error) }
  }

  nonisolated private static func compress(_ url: URL) -> String? {
    let scoped = url.startAccessingSecurityScopedResource()
    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
    guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 16_000_000,
      let source = CGImageSourceCreateWithURL(url as CFURL, nil),
      let type = CGImageSourceGetType(source),
      [UTType.jpeg, .png, .webP].contains(where: { $0.identifier == type as String })
    else { return nil }
    var limit = 900
    while limit > 0 {
      guard
        let image = CGImageSourceCreateThumbnailAtIndex(
          source, 0,
          [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: limit,
          ] as CFDictionary),
        let data = UIImage(cgImage: image).jpegData(compressionQuality: 0.86)
      else { return nil }
      let encoded = "data:image/jpeg;base64," + data.base64EncodedString()
      if encoded.count <= 45000 { return encoded }
      limit = limit * 4 / 5
    }
    return nil
  }
}
