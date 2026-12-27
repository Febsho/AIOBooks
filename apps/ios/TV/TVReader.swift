import AIOBooksKit
import SwiftUI

/// Pages on the big screen. Left and right turn, up and down scroll a text.
struct TVReaderView: View {
  let item: LibraryItem
  @Environment(TVStore.self) private var store
  @State private var file = 0
  @State private var page = 0
  @State private var count = 0
  @State private var image: UIImage?
  @State private var paragraphs: [String] = []
  @State private var line = 0
  @State private var loading = true
  @State private var ready = false
  @State private var error = ""

  var body: some View {
    ZStack {
      Color.black.ignoresSafeArea()
      if let image {
        Image(uiImage: image).resizable().scaledToFit().ignoresSafeArea()
      } else if !paragraphs.isEmpty {
        ScrollViewReader { proxy in
          ScrollView {
            VStack(alignment: .leading, spacing: 24) {
              ForEach(paragraphs.indices, id: \.self) { Text(paragraphs[$0]).id($0) }
            }
            .font(.system(.title3, design: .serif)).frame(width: 1200, alignment: .leading)
          }
          .onChange(of: line) { withAnimation { proxy.scrollTo(line, anchor: .top) } }
        }
      } else if !error.isEmpty {
        Text(error).foregroundStyle(.secondary)
      }
      if loading { ProgressView() }
    }
    .overlay(alignment: .bottomTrailing) {
      if count > 0 { Text("\(page + 1) / \(count)").font(.caption.monospacedDigit()).foregroundStyle(.secondary) }
    }
    .focusable()
    .onMoveCommand { direction in
      switch direction {
      case .left: turn(-1)
      case .right: turn(1)
      case .up: line = max(0, line - 3)
      case .down: line = min(max(0, paragraphs.count - 1), line + 3)
      @unknown default: break
      }
    }
    .task {
      let mark = store.position(item.id)
      if let mark { file = ReaderProgress.resumeFile(mark, files: item.files.count) }
      await load(resume: mark)
      ready = true
    }
  }

  private func turn(_ step: Int) {
    guard ready, !loading else { return }
    if (0..<count).contains(page + step) {
      page += step
    } else if item.files.indices.contains(file + step) {
      file += step
      page = step > 0 ? 0 : Int.max
    } else { return }
    Task { await load() }
  }

  private func load(resume: Position? = nil) async {
    guard let client = store.client else { return }
    loading = true
    error = ""
    defer { loading = false }
    do {
      let options = ReaderOptions(inline: true, width: 1920)
      var wanted = page == Int.max ? 0 : page
      var reply = try await client.readerPage(itemID: item.id, file: file, page: wanted, options: options)
      // The place inside a file is only known once its page count is.
      let target = page == Int.max ? max(0, reply.count - 1)
        : resume.map { ReaderProgress.resumePage($0, file: file, files: item.files.count, count: reply.count) } ?? wanted
      if target != wanted {
        wanted = target
        reply = try await client.readerPage(itemID: item.id, file: file, page: wanted, options: options)
      }
      page = wanted
      count = reply.count
      line = 0
      if let data = reply.inlineImage {
        image = UIImage(data: data)
      } else if !reply.image.isEmpty {
        image = UIImage(data: try await client.resource(reply.image).data)
      } else {
        image = nil
      }
      paragraphs = image == nil ? reply.text.split(separator: "\n").map(String.init) : []
      if image == nil && paragraphs.isEmpty { error = "This page is empty." }
      if count > 0 {
        await store.save(item, ReaderProgress.position(file: file, files: item.files.count, page: page, count: count))
      }
    } catch {
      image = nil
      paragraphs = []
      self.error = "This title could not be opened on Apple TV."
    }
  }
}
