import AIOBooksKit
import SwiftUI

struct FinishTitleButton: View {
  let item: LibraryItem
  @Environment(AppModel.self) private var model

  var body: some View {
    let finished = model.saved.isFinished(item)
    Button(finished ? "Mark as not finished" : "Mark as finished",
           systemImage: finished ? "checkmark.circle.badge.xmark" : "checkmark.circle") {
      model.saved.mark(item, finished: !finished, model: model)
    }
  }
}

struct FinishedTitlesView: View {
  @Environment(AppModel.self) private var model
  var body: some View {
    let entries = model.saved.finishedThisYear()
    List {
      if entries.isEmpty { ContentUnavailableView("No finished titles this year", systemImage: "checkmark.circle") }
      ForEach(entries, id: \.key) { entry in
        HStack {
          if let item = model.ownershipIndex[entry.key]?.first(where: { $0.kind == entry.kind }) {
            Button { model.open(item) } label: { title(entry) }.buttonStyle(.plain)
          } else { title(entry) }
          Spacer()
          Button("Remove from finished", systemImage: "minus.circle") {
            model.saved.unfinish(entry.key, model: model)
          }.labelStyle(.iconOnly).buttonStyle(.borderless)
        }.swipeActions {
          Button("Remove", systemImage: "trash", role: .destructive) {
            model.saved.unfinish(entry.key, model: model)
          }
        }
      }
      YearGoalButton { goal in Text(goal > 0 ? "Edit yearly goal" : "Set yearly goal") }
    }.navigationTitle("Finished this year")
  }

  private func title(_ entry: SavedState.Finished) -> some View {
    VStack(alignment: .leading) {
      Text(entry.title).font(.headline)
      Text(entry.author).font(.caption).foregroundStyle(.secondary).lineLimit(1)
    }
  }
}

struct LibraryTitleRail: View {
  let title: String
  let items: [LibraryItem]
  let source: String
  @Environment(AppModel.self) private var model

  var body: some View {
    if !items.isEmpty {
      VStack(alignment: .leading, spacing: 8) {
        Text(title).font(.shelfHeading).accessibilityAddTraits(.isHeader)
        ScrollView(.horizontal) {
          LazyHStack(alignment: .top, spacing: 12) {
            ForEach(items, id: \.id) { item in
              let id = source + "/" + item.id
              Button { model.open(item, source: id) } label: {
                VStack(alignment: .leading, spacing: 4) {
                  item.artwork(id, pixelLimit: 360).frame(width: 105, height: 148)
                    .overlay(alignment: .bottom) {
                      if let mark = model.positions[item.id], mark.reset != true {
                        ProgressView(value: min(1, max(0, mark.done))).padding(5).background(.black.opacity(0.6))
                          .accessibilityLabel("Progress")
                      }
                    }
                  Text(item.title).font(.caption.bold()).lineLimit(2, reservesSpace: true)
                  Text(item.author).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }.frame(width: 105, alignment: .leading)
              }.buttonStyle(.plain)
            }
          }
        }.scrollIndicators(.hidden)
      }
    }
  }
}

struct CollectionsRail: View {
  @Environment(AppModel.self) private var model
  @State private var creating = false
  @State private var name = ""

  var body: some View {
    let collections = model.settings.values.collections
    VStack(alignment: .leading, spacing: 8) {
      HStack {
        Text("Collections").font(.shelfHeading).accessibilityAddTraits(.isHeader)
        Spacer()
        Button("New collection", systemImage: "plus") {
          name = ""
          creating = true
        }.labelStyle(.iconOnly).buttonStyle(.glass)
      }
      if collections.isEmpty {
        Text("Group titles into collections").font(.subheadline).foregroundStyle(.secondary)
      } else {
        ScrollView(.horizontal) {
          HStack {
            ForEach(collections) { collection in
              NavigationLink(value: Route.collection(collection.id)) {
                Label(collection.name, systemImage: "rectangle.stack.fill")
                  .lineLimit(1).padding(.horizontal, 12).padding(.vertical, 8)
                  .glassEffect(.regular.interactive())
              }.buttonStyle(.plain)
            }
          }
        }.scrollIndicators(.hidden)
      }
    }
    .alert("New collection", isPresented: $creating) {
      TextField("Name", text: $name)
      Button("Create") {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !title.isEmpty { model.saveCollection(BookCollection(name: String(title.prefix(200)), created: ProfileSettings.now)) }
      }
      Button("Cancel", role: .cancel) {}
    }
  }
}

struct CollectionView: View {
  let id: UUID
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @State private var editing = false
  @State private var deleting = false
  @State private var renaming = false
  @State private var name = ""

  var body: some View {
    if let collection = model.settings.values.collections.first(where: { $0.id == id }) {
      List {
        let items = editing ? model.library : collection.items.compactMap { id in model.library.first { $0.id == id } }
        if items.isEmpty { ContentUnavailableView("No titles in this collection", systemImage: "rectangle.stack") }
        ForEach(items, id: \.id) { item in
          Button {
            if editing {
              var update = collection
              if update.items.contains(item.id) { update.items.removeAll { $0 == item.id } }
              else { update.items.append(item.id) }
              model.saveCollection(update)
            } else { model.open(item, source: "collection/\(id)/" + item.id) }
          } label: {
            HStack {
              item.artwork("collection/\(id)/" + item.id, pixelLimit: 180).frame(width: 50)
              VStack(alignment: .leading) {
                Text(item.title).font(.headline).lineLimit(2)
                Text(item.author).font(.caption).foregroundStyle(.secondary).lineLimit(1)
              }
              Spacer()
              if editing { Image(systemName: collection.items.contains(item.id) ? "checkmark.circle.fill" : "circle") }
            }
          }.buttonStyle(.plain)
        }
      }.navigationTitle(collection.name)
        .toolbar {
          Button(editing ? "Done" : "Edit titles") { editing.toggle() }
          Menu("Collection options", systemImage: "ellipsis.circle") {
            Button("Rename", systemImage: "pencil") { name = collection.name; renaming = true }
            Button("Delete collection", systemImage: "trash", role: .destructive) { deleting = true }
          }
        }
        .alert("Rename collection", isPresented: $renaming) {
          TextField("Name", text: $name)
          Button("Save") {
            let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { return }
            var update = collection
            update.name = String(title.prefix(200))
            model.saveCollection(update)
          }
          Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Delete this collection?", isPresented: $deleting, titleVisibility: .visible) {
          Button("Delete collection", role: .destructive) { model.deleteCollection(collection); dismiss() }
        }
    } else { ContentUnavailableView("Collection unavailable", systemImage: "rectangle.stack") }
  }
}

struct TitleBookmarksView: View {
  let item: LibraryItem
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    NavigationStack {
      List {
        TimelineBookmarkRows(marks: model.account.bookmarks.bookmarks(of: item.id),
          selected: { _ in false }, jump: { mark in
            dismiss()
            model.open(item, bookmark: mark)
          }, edit: { draft = $0 }, delete: { mark in
            model.account.change(model) { $0.remove(mark.id) }
          })
      }.navigationTitle("Bookmarks").navigationBarTitleDisplayMode(.inline)
        .toolbar { Button("Done") { dismiss() } }
        .sheet(item: $draft) { mark in
          BookmarkEditor(bookmark: mark, adding: false) { note in
            model.account.change(model) { $0.edit(mark.id, text: note) }
          }
        }
    }
  }

  @State private var draft: Bookmark?
}
