import AIOBooksKit
import SwiftUI

/// Several bookmarks for each title, each with its own note.
struct ReaderBookmarks: View {
  let reader: LibraryPages
  let jump: (Bookmark) -> Void
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @State private var editing: Bookmark?
  @State private var quoting = false

  private var draft: Bookmark {
    let chapter = reader.chapter(at: reader.page).flatMap { reader.contents.starts[$0] }
    let label = [chapter, "Page \(reader.page + 1)"].compactMap(\.self).joined(separator: " · ")
    return Bookmark(item: reader.book.id, file: reader.file, page: reader.page, count: reader.count,
                    label: label, text: "")
  }

  var body: some View {
    let bookmarks = model.account.bookmarks.bookmarks(of: reader.book.id)
    NavigationStack {
      List {
        Section {
          Button("Add bookmark on this page", systemImage: "bookmark") {
            editing = draft
          }.disabled(reader.loading || reader.visible.isEmpty)
          Button("Quotes", systemImage: "quote.opening") { quoting = true }
        }
        if bookmarks.isEmpty {
          Text("No bookmarks yet. Add as many as you like, each with its own note. They appear on all your devices.")
            .foregroundStyle(.secondary)
        } else {
          Section {
            ForEach(bookmarks) { mark in
              Button {
                dismiss()
                jump(mark)
              } label: { row(mark) }
                .foregroundStyle(.primary)
                .swipeActions {
                  Button("Delete", systemImage: "trash", role: .destructive) { remove(mark) }
                  Button("Edit note", systemImage: "pencil") { editing = mark }
                }
                .contextMenu {
                  Button("Edit note", systemImage: "pencil") { editing = mark }
                  Button("Delete", systemImage: "trash", role: .destructive) { remove(mark) }
                }
            }
          } footer: { Text("Swipe a bookmark to edit or delete it.") }
        }
      }.readableContent()
      .navigationTitle("Bookmarks").navigationBarTitleDisplayMode(.inline)
      .toolbar { Button("Close", systemImage: "xmark") { dismiss() } }
      .sheet(item: $editing) { mark in
        let adding = !bookmarks.contains { $0.id == mark.id }
        BookmarkEditor(bookmark: mark, adding: adding) { text in
          model.account.change(model) {
            if adding {
              var next = mark
              next.text = text
              $0.add(next)
            } else { $0.edit(mark.id, text: text) }
          }
        }
      }
      .sheet(isPresented: $quoting) {
        var next = draft
        next.title = reader.book.title
        next.author = reader.book.author
        return QuotesView(draft: next).readerDark()
      }
    }.presentationDetents([.medium, .large]).readerDark()
    .sensoryFeedback(.impact, trigger: bookmarks.count)
  }

  private func remove(_ mark: Bookmark) { model.account.change(model) { $0.remove(mark.id) } }

  private func row(_ mark: Bookmark) -> some View {
    VStack(alignment: .leading, spacing: 5) {
      Label(mark.label.isEmpty ? "Page \(mark.page + 1)" : mark.label, systemImage: "bookmark.fill").font(.headline)
      if !mark.quote.isEmpty { Text("“\(mark.quote)”").font(.system(.callout, design: .serif)) }
      if !mark.text.isEmpty { Text(mark.text).font(.callout) }
      HStack(spacing: 6) {
        if reader.book.files.count > 1, reader.book.files.indices.contains(mark.file) {
          Text(reader.fileTitle(mark.file)).lineLimit(1)
        }
        Text(Date(timeIntervalSince1970: Double(mark.created) / 1000), format: .dateTime.day().month().year())
      }.font(.caption).foregroundStyle(.secondary)
    }.padding(.vertical, 4).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
  }
}

struct BookmarkEditor: View {
  let bookmark: Bookmark
  let adding: Bool
  let save: (String) -> Void
  @Environment(\.dismiss) private var dismiss
  @State private var text = ""
  @FocusState private var focused: Bool

  var body: some View {
    NavigationStack {
      Form {
        Section(bookmark.label) {
          TextField("Add a note (optional)", text: $text, axis: .vertical).lineLimit(4...12).focused($focused)
        }
      }.readableContent()
      .navigationTitle(adding ? "New bookmark" : "Edit note").navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("Save") {
            save(text.trimmingCharacters(in: .whitespacesAndNewlines))
            dismiss()
          }.disabled(text.count > BookmarkShelf.noteLimit)
        }
      }
      .onAppear {
        text = bookmark.text
        focused = true
      }
    }.presentationDetents([.medium, .large]).readerDark()
  }
}
