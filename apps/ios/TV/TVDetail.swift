import AIOBooksKit
import SwiftUI

struct TVDetailView: View {
  let book: Book
  @Environment(TVStore.self) private var store
  @State private var full: Book?
  @State private var releases: [Release] = []
  @State private var status = ""
  @State private var working = false
  @State private var searching = false

  var body: some View {
    let shown = full ?? book
    let owned = store.owned(book)
    ScrollView {
      HStack(alignment: .top, spacing: 70) {
        TVCover(path: book.cover, title: book.title, ratio: book.kind.tvRatio).frame(width: 440)
        VStack(alignment: .leading, spacing: 24) {
          Text(shown.title).font(.system(size: 52, weight: .bold, design: .serif))
          Text(shown.author).font(.title3).foregroundStyle(.secondary)
          if !shown.description.isEmpty { Text(shown.description).font(.callout).lineLimit(7) }
          HStack(spacing: 30) {
            if let owned {
              Button(book.kind == .audio ? "Play" : "Read", systemImage: book.kind == .audio ? "play.fill" : "book.fill") {
                store.open(owned)
              }
            } else if book.kind != .manga {
              Button(book.kind == .audio ? "Play" : "Read", systemImage: "play.fill") { play() }
                .disabled(working)
            }
            Button("Sources", systemImage: "list.bullet") { findSources() }.disabled(working || searching)
          }
          if working || searching { ProgressView() }
          if !status.isEmpty { Text(status).font(.callout).foregroundStyle(.secondary) }
          // Each row is one button: the whole area starts that source.
          ForEach(Array(releases.enumerated()), id: \.offset) { _, release in
            Button { start(release) } label: {
              VStack(alignment: .leading, spacing: 6) {
                Text(release.display?.name ?? release.title).font(.headline).lineLimit(2)
                Text(release.display?.description ?? release.source).font(.caption).foregroundStyle(.secondary).lineLimit(3)
              }
              .frame(maxWidth: .infinity, alignment: .leading)
              .padding(.vertical, 8)
            }
            .disabled(working)
          }
        }
        .focusSection()
        .frame(maxWidth: .infinity, alignment: .leading)
      }
    }
    .background { TVCanvas() }
    .task {
      guard book.description.isEmpty, let client = store.client else { return }
      full = try? await client.detail(id: book.id).book
    }
  }

  private func play() {
    run {
      guard let client = store.client else { return }
      let reply = try await client.play(catalogID: book.id, kind: book.kind, language: "")
      if let id = reply.itemId { try await finish(id) }
      else if let job = reply.jobId { try await wait(job) }
      else {
        status = reply.message ?? "Choose a source."
        findSources()
      }
    }
  }

  private func findSources() {
    guard let client = store.client, !searching else { return }
    searching = true
    Task {
      defer { searching = false }
      do {
        let reply = try await client.search(query: book.title, kind: book.kind, catalogID: book.id)
        releases = reply.results.compactMap { if case .release(let release) = $0 { release } else { nil } }
        if releases.isEmpty { status = "No source found. Your server owner can add sources in the web app." }
      } catch { store.report(error) }
    }
  }

  private func start(_ release: Release) {
    run {
      guard let client = store.client else { return }
      let selection = ReleaseSelection(id: release.id, catalogID: book.id)
      let review = try await client.reviewDownload(selection)
      let job = try await client.startDownload(selection, reviewID: review.reviewId, allowFallback: true, stream: true)
      if !job.jobId.isEmpty { try await wait(job.jobId) }
      else if !job.itemId.isEmpty { try await finish(job.itemId) }
    }
  }

  private func run(_ work: @escaping () async throws -> Void) {
    working = true
    status = "Looking for the best source…"
    Task {
      defer { working = false }
      do { try await work() }
      catch { status = ""; store.report(error) }
    }
  }

  /// Follows the server until the title can be opened.
  private func wait(_ id: String) async throws {
    guard let client = store.client else { return }
    while !Task.isCancelled {
      let jobs = try await client.jobs().jobs
      guard let job = jobs.first(where: { $0.id == id }) else { break }
      status = job.detail.isEmpty ? job.status : job.detail
      if let item = job.itemId, !item.isEmpty, job.committed == true || !job.active {
        try await finish(item)
        return
      }
      if !job.active { return }
      try await Task.sleep(for: .seconds(2))
    }
  }

  private func finish(_ itemID: String) async throws {
    await store.refresh()
    status = ""
    if let item = store.library.first(where: { $0.id == itemID }) { store.open(item) }
  }
}
