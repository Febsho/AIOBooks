import AIOBooksKit
import CryptoKit
import UIKit
import WidgetKit

@MainActor final class ContinueWriter {
  // Older timelines can still be on screen after a different title starts.
  static func token(account: String, id: String) -> String {
    SHA256.hash(data: Data((account + "\n" + id).utf8)).prefix(16)
      .map { String(format: "%02x", $0) }.joined()
  }

  private var last = ContinueSnapshot.read()
  private var artwork: Task<Void, Never>?

  func clear() {
    artwork?.cancel()
    artwork = nil
    if ContinueSnapshot.store([], replacing: last) { WidgetCenter.shared.reloadAllTimelines() }
    last = []
  }

  private func publish(_ books: [ContinueSnapshot]) {
    guard books != last, ContinueSnapshot.store(books, replacing: last) else { return }
    for selection in WidgetSelection.allCases where selection.visible(last) != selection.visible(books) {
      WidgetCenter.shared.reloadTimelines(ofKind: selection.rawValue)
    }
    last = books
  }

  func update(_ model: AppModel) {
    guard model.active else { return }
    let positions = model.positions
    let recent = model.library.compactMap { item -> (LibraryItem, Position)? in
      guard !model.saved.isSetAside(item, at: positions[item.id]), (!model.offline || model.local(item.id) != nil) else { return nil }
      if let active = model.playback.current, active.id == item.id, model.playback.playing {
        let stamp = positions[item.id]
        return (item, .init(at: max(stamp?.at ?? 0, ProfileSettings.now), done: stamp?.done ?? 0,
                            file: stamp?.file ?? 0, value: stamp?.value, left: stamp?.left))
      }
      guard let mark = positions[item.id], mark.reset != true, mark.at > 0 else { return nil }
      return (item, mark)
    }.sorted { $0.1.at > $1.1.at }
    guard !recent.isEmpty else { clear(); return }

    var counts: [ContinueSnapshot.Format: Int] = [:]
    var books: [ContinueSnapshot] = []
    var missing: [String: String] = [:]
    for (item, mark) in recent {
      let format: ContinueSnapshot.Format = switch item.kind {
      case .audio: .audio
      case .ebook: .ebook
      case .manga: .manga
      case .comic: .comic
      default: .other
      }
      guard counts[format, default: 0] < 3 else { continue }
      counts[format, default: 0] += 1
      let token = Self.token(account: model.accountID, id: item.id)
      let source = item.cover.isEmpty ? "" : Self.token(account: token, id: item.cover)
      let hue = last.first { $0.source == source }?.hue
      if hue == nil, !source.isEmpty { missing[source] = item.cover }
      books.append(.init(token: token, title: String(item.title.prefix(96)),
                         author: String(item.author.prefix(64)), format: format,
                         percent: Int((min(1, max(0, mark.done)) * 100).rounded()),
                         remaining: Self.remaining(item, mark), source: source, hue: hue,
                         playing: format == .audio && model.playback.current?.id == item.id && model.playback.playing))
    }
    if Set(books.map(\.source)) != Set(last.map(\.source)) {
      artwork?.cancel()
      artwork = nil
    }
    publish(books)
    guard artwork == nil, !missing.isEmpty else { return }
    artwork = Task { [covers = model.covers, client = model.client] in
      defer { if !Task.isCancelled { artwork = nil } }
      await withTaskGroup(of: (String, Data, Double)?.self) { group in
        for (key, path) in missing {
          group.addTask {
            guard let (data, hue) = await covers.widgetArt(path, client: client) else { return nil }
            return (key, data, hue)
          }
        }
        var ready: [String: Double] = [:]
        @MainActor func flush() {
          var updated = last
          for i in updated.indices {
            if let hue = ready[updated[i].source] { updated[i].hue = hue }
          }
          publish(updated)
          ready.removeAll()
        }
        for await result in group {
          guard !Task.isCancelled, let (key, data, hue) = result,
                last.contains(where: { $0.source == key }) else { continue }
          if ContinueSnapshot.write(data, key: key) { ready[key] = hue }
          // Don't hold the current title behind a slow older cover.
          if key == last.first?.source { flush() }
        }
        if !Task.isCancelled { flush() }
      }
    }
  }

  private static func remaining(_ item: LibraryItem, _ mark: Position) -> String? {
    if item.kind == .audio {
      guard let left = mark.left, left > 0 else { return nil }
      return left < 60 ? "<1 min left" : HomeText.duration(left) + " left"
    }
    guard let value = mark.value, value >= 0, value < Double(Int32.max) else { return nil }
    let page = Int(value) + 1
    if let count = mark.count, count >= page, item.files.count <= 1 || mark.file == item.files.count - 1 {
      return count - page == 1 ? "1 page left" : "\(count - page) pages left"
    }
    return "Page \(page)"
  }
}

private extension CoverCache {
  func widgetArt(_ path: String, client: AIOBooksClient) async -> (Data, Double)? {
    // Use the library's exact cache key first, then the catalog's preview aliases.
    var art = cached(path, limit: 1)
    if art == nil { art = try? await image(path, client: client, limit: 280) }
    if art == nil {
      art = try? await CatalogArtwork.image(path, alternate: "", client: client, covers: self, limit: 280)
    }
    guard let art, !Task.isCancelled else { return nil }
    let hue = palette(image: art).first?.hue ?? 0.6
    // Flatten transparency and wide-gamut inputs into a bounded, single-frame SDR bitmap.
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    format.opaque = true
    format.preferredRange = .standard
    for edge: CGFloat in [280, 200, 136, 88] {
      let ratio = min(1, edge / max(art.size.width, art.size.height))
      let size = CGSize(width: max(1, floor(art.size.width * ratio)), height: max(1, floor(art.size.height * ratio)))
      let rect = CGRect(origin: .zero, size: size)
      let data = UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.72) { ctx in
        UIColor.white.setFill()
        ctx.fill(rect)
        art.draw(in: rect)
      }
      if data.count <= 12 * 1024 { return (data, hue) }
    }
    return nil
  }
}

@MainActor final class WidgetPlaybackRequest {
  static let shared = WidgetPlaybackRequest()
  weak var session: Session?

  func perform(token: String, pause: Bool) async {
    guard let session else { return }
    await session.restore()
    for _ in 0..<120 where session.restoring {
      do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
    }
    guard let model = session.model else { return }
    func match() -> LibraryItem? {
      model.library.first { $0.kind == .audio && ContinueWriter.token(account: model.accountID, id: $0.id) == token }
    }
    if match() == nil && !model.offline { await model.refreshLibrary() }
    guard let item = match(), !model.offline || model.local(item.id) != nil else { return }
    if pause {
      if model.playback.current?.id == item.id { model.playback.pause() }
    } else { model.playback.start(item) }
    model.publishWidget()
  }
}
