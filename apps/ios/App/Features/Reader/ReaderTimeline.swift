import AIOBooksKit
import SwiftUI

struct ReaderTimelinePanel: View {
  let reader: LibraryPages
  @Binding var section: TimelineSection
  let jump: (Bookmark) -> Void
  let move: (Int) -> Void
  @Environment(AppModel.self) private var model
  @Environment(\.accent) private var accent
  @State private var draft: Bookmark?

  var body: some View {
    VStack(spacing: 8) {
      HStack {
        Picker("Timeline section", selection: $section) {
          ForEach(TimelineSection.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }.pickerStyle(.segmented)
        Button("Add bookmark", systemImage: "plus") {
          let label = "Page \(reader.page + 1)"
          draft = Bookmark(item: reader.book.id, file: reader.file, page: reader.page, count: reader.count, label: label, text: "")
        }.labelStyle(.iconOnly).buttonStyle(.glass)
      }
      switch section {
      case .chapters:
        ScrollView {
          LazyVStack(alignment: .leading) {
            if reader.contents.starts.isEmpty, !reader.showFiles {
              if reader.indexing { ProgressView("Loading chapters").padding(.vertical, 12) }
              else {
                Text(reader.indexError ? "Chapters are unavailable right now" : "No chapters listed")
                  .foregroundStyle(.secondary).padding(.vertical, 12)
              }
            }
            // A comic or manga often keeps every chapter in its own file.
            if reader.showFiles {
              ForEach(reader.book.files.indices, id: \.self) { file in
                let selected = file == reader.file
                Button { if !selected { reader.select(file) } } label: {
                  Label(reader.fileTitle(file), systemImage: selected ? "checkmark.circle.fill" : "book.closed")
                    .frame(maxWidth: .infinity, alignment: .leading).padding(6).contentShape(Rectangle())
                }.buttonStyle(.plain).foregroundStyle(selected ? accent : .primary)
                  .accessibilityAddTraits(selected ? .isSelected : [])
              }
            }
            ForEach(reader.contents.starts.keys.sorted(), id: \.self) { page in
              let selected = reader.chapter(at: reader.page) == page
              Button { move(page) } label: {
                Label(reader.contents.starts[page] ?? "Page \(page + 1)", systemImage: selected ? "checkmark.circle.fill" : "text.alignleft")
                  .frame(maxWidth: .infinity, alignment: .leading).padding(6)
                  .padding(.leading, CGFloat(reader.chapterLevels[page, default: 0]) * 12).contentShape(Rectangle())
              }.buttonStyle(.plain).foregroundStyle(selected ? accent : .primary)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
          }
        }.frame(maxHeight: 170).task(id: reader.file) { await reader.scanHeadings() }
      case .bookmarks:
        ScrollView {
          LazyVStack {
            TimelineBookmarkRows(marks: model.account.bookmarks.bookmarks(of: reader.book.id),
              selected: { $0.file == reader.file && $0.page(of: reader.count) == reader.page }, jump: jump,
              edit: { draft = $0 },
              delete: { mark in model.account.change(model) { $0.remove(mark.id) } })
          }
        }.frame(maxHeight: 170)
      case .pages:
        ScrollView(.horizontal) {
          LazyHStack(spacing: 10) {
            ForEach(0..<reader.count, id: \.self) { page in
              Button { move(page) } label: {
                ReaderPageThumbnail(reader: reader, page: page, selected: reader.visible.contains { $0.id == page })
              }.buttonStyle(.plain).id(page)
            }
          }.scrollTargetLayout().padding(.horizontal, 2)
        }.defaultScrollAnchor( UnitPoint(x: reader.count > 1 ? Double(reader.page) / Double(reader.count - 1) : 0, y: 0.5))
          .frame(height: 114)
      }
    }.sheet(item: $draft) { mark in
      let adding = !model.account.bookmarks.bookmarks(of: mark.item).contains { $0.id == mark.id }
      BookmarkEditor(bookmark: mark, adding: adding) { note in
        model.account.change(model) {
          if adding {
            var entry = mark
            entry.text = note
            $0.add(entry)
          } else { $0.edit(mark.id, text: note) }
        }
      }.readerDark()
    }
  }
}

private struct ReaderPageThumbnail: View {
  let reader: LibraryPages
  let page: Int
  let selected: Bool
  @State private var leaf: LibraryLeaf?
  @Environment(\.accent) private var accent

  var body: some View {
    VStack(spacing: 2) {
      RoundedRectangle(cornerRadius: 5).fill(.white.opacity(0.10))
        .overlay {
          if let image = leaf?.image {
            Image(uiImage: image).resizable().scaledToFit()
          } else if let text = leaf?.text {
            Text(text).font(.system(size: 5, design: .serif)).frame(maxHeight: .infinity, alignment: .top)
              .padding(3).foregroundStyle(.black).background(.white)
          } else { Image(systemName: "doc") }
        }.frame(width: 58, height: 84).clipped()
        .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(selected ? accent : .clear, lineWidth: 2) }
      Text(String(page + 1)).font(.caption2.monospacedDigit())
    }.task(id: reader.recapKey.file) { leaf = await reader.thumbnail(page) }
      .accessibilityLabel("Page \(page + 1)").accessibilityAddTraits(selected ? .isSelected : [])
  }
}

struct ReaderSearchView: View {
  let reader: LibraryPages
  let jump: (Int) -> Void
  @Environment(\.dismiss) private var dismiss
  @State private var query = ""
  @State private var hits: [BookSearch.Hit] = []
  @State private var loading = false
  @State private var more = false
  @State private var error: String?

  var body: some View {
    NavigationStack {
      List {
        if loading { ProgressView("Searching book") }
        else if let error { Text(error) }
        else if hits.isEmpty {
          ContentUnavailableView(query.isEmpty ? "Search in this book" : "No matches", systemImage: "magnifyingglass")
        }
        ForEach(hits.indices, id: \.self) { index in
          let hit = hits[index]
          Button {
            dismiss()
            jump(hit.page)
          } label: {
            VStack(alignment: .leading, spacing: 4) {
              Text("Page \(hit.page + 1)").font(.caption.bold()).foregroundStyle(.tint)
              Text("\(hit.before)\(Text(hit.match).bold())\(hit.after)")
            }
          }.buttonStyle(.plain)
        }
        if more { Text("More matches exist. Try a more specific search.").font(.footnote) }
      }.readableContent().searchable(text: $query, prompt: "Text on the page")
        .navigationTitle("Search in book").navigationBarTitleDisplayMode(.inline)
        .toolbar { Button("Close", systemImage: "xmark") { dismiss() } }
        .task(id: query) {
          hits = []; error = nil; more = false
          let term = query.split(whereSeparator: \.isWhitespace).joined(separator: " ")
          loading = term.count >= 2
          guard loading else { return }
          do {
            try await Task.sleep(for: .milliseconds(300))
            let result = try await reader.search(term)
            try Task.checkCancellation()
            hits = result.hits; more = result.more; loading = false
          } catch {
            if !Task.isCancelled { self.error = errorMessage(error); loading = false }
          }
        }
    }
  }
}
