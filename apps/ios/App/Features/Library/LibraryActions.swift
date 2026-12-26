import AIOBooksKit
import SwiftUI

/// What the long-press menu of a title asks the page to show.
@MainActor @Observable final class LibraryActionState {
  var bookmarks: LibraryItem?
  var collecting: LibraryItem?
  var deleting: LibraryItem?
  var foldering: LibraryItem?
  var renaming: MangaSeries?
  private(set) var busy = false

  func change(_ item: LibraryItem, delete: Bool = false, model: AppModel) {
    guard !busy else { return }
    busy = true
    Task {
      defer { busy = false }
      do {
        if delete {
          // Collections go on with a version that is still there.
          let others = model.versions(of: item).map(\.id).filter { $0 != item.id }
          _ = try await model.client.deleteLibraryItem(id: item.id)
          if model.active { model.replaceInCollections(item.id, with: others) }
        }
        if model.playback.current?.id == item.id { model.playback.stop(save: false) }
        if model.playback.reading?.id == item.id { model.playback.reading = nil }
        await model.playback.pendingSave?.value
        guard model.active else { return }
        model.tracking.cancelPending(for: item.id)
        if delete {
          model.removeDownload(item.id)
          model.library.removeAll { $0.id == item.id }
          try model.downloads.update(model.library)
          await model.refreshLibrary()
        }
        try await model.progress.reset(itemID: item.id)
        await model.refreshPositions()
        await model.playback.flush()
      } catch { model.report(error) }
    }
  }
}

struct LibraryMenu: View {
  let item: LibraryItem
  let state: LibraryActionState
  var options = ReaderOptions()
  var details = true
  @Environment(AppModel.self) private var model

  var body: some View {
    Button(item.kind == .audio ? "Listen" : "Read", systemImage: item.kind == .audio ? "play" : "book") {
      model.requestPlay(item)
    }
    if details { Button("Details", systemImage: "info.circle") { model.router.push(.owned(item.id)) } }
    let versions = model.versions(of: item)
    if versions.count > 1 {
      Menu("Versions", systemImage: "square.stack") {
        Picker("Versions", selection: Binding(get: { item.id }, set: { id in
          if let version = versions.first(where: { $0.id == id }) { model.use(version) }
        })) {
          ForEach(versions, id: \.id) { Text($0.versionLabel).tag($0.id) }
        }.pickerStyle(.inline)
        Button("Delete the version in use", systemImage: "trash", role: .destructive) { state.deleting = item }
      }
    }
    DownloadActions(item: item, options: options)
    Button("Edit metadata", systemImage: "pencil") { model.router.push(.editor(item.id)) }
    FinishTitleButton(item: item)
    RatingMenu(item: item)
    FolderMenu(item: item, state: state)
    Button("Bookmarks", systemImage: "bookmark") { state.bookmarks = item }
    Menu("Collections", systemImage: "rectangle.stack") {
      let ids = Set(versions.map(\.id))
      ForEach(model.settings.values.collections) { collection in
        let included = !ids.isDisjoint(with: collection.items)
        Button(collection.name, systemImage: included ? "checkmark" : "plus") {
          model.updateCollection(collection.id) {
            if included { $0.items.removeAll(where: ids.contains) } else { $0.items.append(item.id) }
          }
        }
      }
      Button("New collection", systemImage: "plus") { state.collecting = item }
    }
    if let mark = model.positions[item.id], mark.reset != true {
      Button("Reset progress", systemImage: "arrow.counterclockwise") { state.change(item, model: model) }
    }
    Button("Delete from library", systemImage: "trash", role: .destructive) { state.deleting = item }
  }
}

private struct LibraryActionPresentation: ViewModifier {
  @Bindable var state: LibraryActionState
  @Environment(AppModel.self) private var model

  func body(content: Content) -> some View {
    content
      .folderPrompts(state)
      .sheet(item: $state.bookmarks) { TitleBookmarksView(item: $0) }
      .sheet(item: $state.collecting) { NewCollectionView(items: [$0.id]) }
      .alert(
        "Delete “\(state.deleting?.title ?? "")”?",
        isPresented: Binding(get: { state.deleting != nil }, set: { if !$0 { state.deleting = nil } }),
        presenting: state.deleting
      ) { item in
        Button("Delete", role: .destructive) { state.change(item, delete: true, model: model) }
        Button("Cancel", role: .cancel) {}
      } message: { item in
        Text((model.versions(of: item).count > 1 ? "Only this version is deleted: \(item.versionLabel). " : "")
          + "Its files are removed from the server and from Audiobookshelf. This cannot be undone.")
      }
  }
}

extension View {
  func libraryActions(_ state: LibraryActionState) -> some View {
    modifier(LibraryActionPresentation(state: state))
  }
}

/// A cover in the one frame that all grids and shelves share.
struct TileCover<Cover: View>: View {
  static var ratio: CGFloat { 2 / 3 }
  @ViewBuilder let cover: () -> Cover
  var body: some View {
    Color.clear.aspectRatio(Self.ratio, contentMode: .fit)
      .overlay { cover().frame(maxWidth: .infinity, maxHeight: .infinity) }
  }
}

struct LibraryCover: View {
  let item: LibraryItem
  let source: String
  var pixelLimit = 560
  var badges = true
  @Environment(AppModel.self) private var model

  var body: some View {
    let versions = badges ? model.versions(of: item).count : 1
    let folder = model.mangaSeries.first { $0.id == model.chapterFolders[item.id] }
    TileCover {
      CoverView(path: item.cover, title: item.title, author: item.author, kind: item.kind, source: source,
                pixelLimit: pixelLimit, fixedRatio: 2 / 3, chapterID: folder == nil ? nil : item.id,
                fallback: folder?.cover ?? "")
    }
      // The page and the tile name the title next to the cover.
      .accessibilityHidden(true)
      .overlay(alignment: .bottom) {
        if let mark = model.positions[item.id], mark.reset != true {
          ProgressView(value: min(1, max(0, mark.done))).padding(5).background(.black.opacity(0.67))
            .accessibilityLabel("Progress")
        }
      }
      .clipShape(.rect(cornerRadius: 10))
      .overlay(alignment: .topLeading) {
        if versions > 1 {
          Text("\(versions) versions").font(.caption2.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
            .foregroundStyle(.white).padding(.horizontal, 7).padding(.vertical, 3)
            .background(.black.opacity(0.75), in: .capsule).padding(5)
        }
      }
      .overlay(alignment: .topTrailing) {
        if badges, model.local(item.id) != nil {
          Image(systemName: "arrow.down.circle.fill").symbolRenderingMode(.palette)
            .foregroundStyle(.white, .black.opacity(0.75)).padding(5).accessibilityLabel("Downloaded")
        }
      }
  }
}

struct LibraryTile: View {
  let item: LibraryItem
  let source: String
  var list = false
  var stacked = false
  var state: LibraryActionState?
  var options = ReaderOptions()
  @Environment(AppModel.self) private var model

  private var detail: String {
    if model.chapterFolders[item.id] != nil {
      return MangaSeries.isRead(model.positions[item.id]) ? "Read" : "Unread"
    }
    let mark = model.positions[item.id].flatMap { $0.reset == true ? nil : $0 }
    if model.saved.isSetAside(item, at: mark) { return "✓ Finished" }
    guard let mark else { return "" }
    if item.kind == .audio { return libraryTime(mark.value ?? 0) }
    if let value = mark.value { return "Page \((value + 1).formatted(.number.precision(.fractionLength(0))))" }
    return mark.done.formatted(.percent.precision(.fractionLength(0)))
  }

  var body: some View {
    let layout = list ? AnyLayout(HStackLayout(alignment: .center, spacing: 12))
      : AnyLayout(VStackLayout(alignment: .leading, spacing: 7))
    let folder = model.mangaSeries.first { $0.id == item.id }
    let tile = Button {
      if let folder { model.router.push(.mangaSeries(folder.id)) }
      else { model.requestPlay(item, source: source) }
    } label: {
      layout {
        LibraryCover(item: item, source: source, pixelLimit: list ? 240 : 560, badges: !list)
          .background {
            if stacked || folder != nil { RoundedRectangle(cornerRadius: 10).fill(.white.opacity(0.17)).offset(x: 5, y: 3) }
          }
          .frame(width: list ? 55 : nil)
        VStack(alignment: .leading, spacing: 4) {
          Text(item.title).font(.headline).lineLimit(2, reservesSpace: !list)
          Text(item.author.isEmpty ? "Unknown author" : item.author).foregroundStyle(.secondary)
            .lineLimit(1).truncationMode(.tail)
          Text(folder.map { "\($0.chapters.count) \($0.isTitleFolder ? "titles" : "chapters")" } ?? [item.medium, detail].filter { !$0.isEmpty }.joined(separator: " · "))
            .foregroundStyle(.tint).lineLimit(1)
          if let fraction = model.fractions[item.id] {
            ProgressView(value: fraction).accessibilityLabel("Downloading")
          }
        }.frame(maxWidth: .infinity, alignment: .leading)
      }.font(.caption).multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
    }.buttonStyle(.plain)
    if let state, let folder { tile.contextMenu { SeriesMenu(folder: folder, state: state) } }
    else if let state { tile.contextMenu { LibraryMenu(item: item, state: state, options: options) } }
    else { tile }
  }
}
