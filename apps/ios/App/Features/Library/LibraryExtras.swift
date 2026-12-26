import AIOBooksKit
import SwiftUI

extension AppModel {
  func rating(of item: LibraryItem) -> Int {
    let key = SavedLibrary.key(title: item.title, author: item.author)
    return saved.state?.ratings?.first { $0.key == key }?.stars ?? 0
  }

  /// No stars takes the rating away.
  func rate(_ item: LibraryItem, stars: Int) {
    let key = SavedLibrary.key(title: item.title, author: item.author)
    let action: SavedAction = stars == 0 ? .unrate(key)
      : .rate(key: key, stars: stars, title: item.title, author: item.author, kind: item.kind)
    Task { await saved.update(action, model: self) }
  }

  /// An empty name takes the titles out of their folder.
  func place(_ items: [String], inFolder name: String) async {
    do {
      _ = try await client.place(items, inFolder: name)
      guard active else { return }
      await refreshLibrary()
    } catch { report(error) }
  }

  func moveInFolder(_ folder: MangaSeries, from index: Int, by step: Int) async {
    var items = folder.chapters
    let next = index + step
    guard items.indices.contains(index), items.indices.contains(next) else { return }
    items.swapAt(index, next)
    do {
      _ = try await client.orderFolder(id: folder.id, items: items)
      guard active else { return }
      await refreshLibrary()
    } catch { report(error) }
  }

  func markRead(_ chapters: [LibraryItem]) async {
    do {
      for chapter in chapters where !MangaSeries.isRead(positions[chapter.id]) {
        var position = positions[chapter.id].flatMap { $0.reset == true ? nil : $0 } ?? Position()
        position.at = 0
        position.done = 1
        position.fileDone = false
        _ = try await progress.save(itemID: chapter.id, kind: chapter.kind, position: position)
      }
      await refreshPositions()
      if !offline { try await syncPositions(pull: false) }
    } catch { report(error) }
  }

  func showSeriesDetails(_ folder: MangaSeries) {
    Task {
      do {
        let book = try await client.seriesDetails(id: folder.id)
        router.push(.detail(Route.Selection(book: book, source: nil)))
      } catch { report(error) }
    }
  }
}

struct StarRow: View {
  let item: LibraryItem
  @Environment(AppModel.self) private var model

  var body: some View {
    let stars = model.rating(of: item)
    HStack(spacing: 2) {
      Text("Your rating").font(.subheadline).foregroundStyle(.secondary).padding(.trailing, 6)
      ForEach(1...5, id: \.self) { value in
        Button { model.rate(item, stars: value == stars ? 0 : value) } label: {
          Image(systemName: value <= stars ? "star.fill" : "star")
            .foregroundStyle(value <= stars ? Color.yellow : Color.secondary)
            .symbolEffect(.bounce, value: value <= stars ? stars : 0)
            .frame(width: 34, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(value == stars ? "Remove rating" : "Rate \(value) of 5")
      }
    }.disabled(model.offline).sensoryFeedback(.selection, trigger: stars)
  }
}

struct RatingMenu: View {
  let item: LibraryItem
  @Environment(AppModel.self) private var model

  var body: some View {
    let stars = model.rating(of: item)
    Menu("Rate", systemImage: stars > 0 ? "star.fill" : "star") {
      ForEach((1...5).reversed(), id: \.self) { value in
        Button(String(repeating: "★", count: value), systemImage: value == stars ? "checkmark" : "star") {
          model.rate(item, stars: value)
        }.accessibilityLabel("\(value) of 5")
      }
      if stars > 0 { Button("Remove rating", systemImage: "star.slash") { model.rate(item, stars: 0) } }
    }.disabled(model.offline)
  }
}

/// Own folders for one title, like the folders of a manga series.
struct FolderMenu: View {
  let item: LibraryItem
  let state: LibraryActionState
  @Environment(AppModel.self) private var model

  var body: some View {
    let current = model.mangaSeries.first { $0.id == model.chapterFolders[item.id] }
    let own = model.mangaSeries.filter { $0.isTitleFolder }
    if current == nil || current?.isTitleFolder == true {
      Menu(current == nil ? "Move to folder" : "Change folder", systemImage: "folder") {
        ForEach(own) { folder in
          Button(folder.title, systemImage: folder.id == current?.id ? "checkmark" : "folder") {
            Task { await model.place([item.id], inFolder: folder.title) }
          }
        }
        Button("New folder", systemImage: "folder.badge.plus") { state.foldering = item }
        if current != nil {
          Button("Remove from folder", systemImage: "folder.badge.minus") {
            Task { await model.place([item.id], inFolder: "") }
          }
        }
      }.disabled(model.offline)
    }
  }
}

/// Long press on the folder of a series, before the chapters are chosen.
struct SeriesMenu: View {
  let folder: MangaSeries
  let state: LibraryActionState
  @Environment(AppModel.self) private var model

  var body: some View {
    let chapters = model.seriesChapters(folder, availableOnly: model.offline)
    if let next = model.continuation(in: folder, chapters: chapters) {
      Button("Continue reading", systemImage: "book") { model.open(next) }
    }
    Button(folder.isTitleFolder ? "Show titles" : "Show chapters", systemImage: "list.bullet") {
      model.router.push(.mangaSeries(folder.id))
    }
    if !folder.isTitleFolder && !model.offline {
      Button("Series details", systemImage: "info.circle") { model.showSeriesDetails(folder) }
    }
    Button("Mark all read", systemImage: "checkmark.circle") { Task { await model.markRead(chapters) } }
    if folder.isTitleFolder && !model.offline {
      Button("Rename folder", systemImage: "pencil") { state.renaming = folder }
      Button("Remove folder", systemImage: "folder.badge.minus", role: .destructive) {
        Task { await model.place(folder.chapters, inFolder: "") }
      }
    }
  }
}

private struct FolderPrompts: ViewModifier {
  @Bindable var state: LibraryActionState
  @Environment(AppModel.self) private var model
  @State private var name = ""

  func body(content: Content) -> some View {
    content
      .alert("New folder", isPresented: Binding(get: { state.foldering != nil },
                                                set: { if !$0 { state.foldering = nil } }),
             presenting: state.foldering) { item in
        TextField("Folder name", text: $name)
        Button("Create") { place([item.id]) }
        Button("Cancel", role: .cancel) { name = "" }
      }
      .alert("Rename folder", isPresented: Binding(get: { state.renaming != nil },
                                                   set: { if !$0 { state.renaming = nil } }),
             presenting: state.renaming) { folder in
        TextField("Folder name", text: $name)
        Button("Rename") { place(folder.chapters) }
        Button("Cancel", role: .cancel) { name = "" }
      }
      .onChange(of: state.renaming?.id) { if let folder = state.renaming { name = folder.title } }
  }

  private func place(_ items: [String]) {
    let value = name.trimmingCharacters(in: .whitespacesAndNewlines)
    name = ""
    guard !value.isEmpty else { return }
    Task { await model.place(items, inFolder: value) }
  }
}

extension View {
  func folderPrompts(_ state: LibraryActionState) -> some View {
    modifier(FolderPrompts(state: state))
  }
}
