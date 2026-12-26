import CryptoKit
import AIOBooksKit
import ImageIO
import SwiftUI

actor CoverCache {
  private final class Entry {
    let image: UIImage
    let limit: Int
    init(_ image: UIImage, limit: Int) { self.image = image; self.limit = limit }
  }
  private let images = NSCache<NSString, Entry>()
  // The actual bitmap may come from an alternate URL or a newer edition.
  // Weak keys can't keep evicted covers alive or reuse another image's palette.
  private let palettes = NSMapTable<UIImage, NSArray>(keyOptions: [.weakMemory, .objectPointerPersonality],
                                                     valueOptions: .strongMemory)
  func palette(image: UIImage) -> [CatalogCoverColor] {
    if let colors = palettes.object(forKey: image) as? [CatalogCoverColor] {
      return colors
    }
    let colors = image.cgImage.map(CatalogArtwork.extractColors) ?? []
    palettes.setObject(colors as NSArray, forKey: image)
    return colors
  }
  private let external: URLSession
  private let directory: URL
  private var paths: Set<String>
  private var cacheGeneration = 0
  init(directory: URL, paths: [String]) {
    self.directory = directory
    self.paths = Set(paths)
    try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let config = URLSessionConfiguration.ephemeral
    config.urlCache = nil
    config.httpCookieStorage = nil
    config.urlCredentialStorage = nil
    external = URLSession(configuration: config)
    images.countLimit = 120
    images.totalCostLimit = 32 * 1024 * 1024
  }
  private struct Request {
    let token: UUID
    let task: Task<Void, Never>
    var limit: Int
    var waiters: [UUID: CheckedContinuation<UIImage?, Error>]
  }
  private var pending: [String: Request] = [:]

  func cached(_ path: String, limit: Int) -> UIImage? {
    guard let entry = images.object(forKey: path as NSString), entry.limit >= limit else { return nil }
    return entry.image
  }

  func offlineImage(_ path: String, limit: Int) -> UIImage? {
    if let image = cached(path, limit: limit) { return image }
    guard paths.contains(path), let data = try? Data(contentsOf: file(path)) else { return nil }
    return thumbnail(data, limit: limit)
  }

  func image(_ path: String, client: AIOBooksClient, limit: Int = 800) async throws -> UIImage? {
    guard !path.isEmpty else { return nil }
    try Task.checkCancellation()
    if let image = cached(path, limit: limit) { return image }
    // A catalog fallback may win while another view still needs the preview.
    // Cancel each waiter independently so the race can finish immediately.
    let id = UUID()
    return try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { continuation in
        if let current = pending[path]?.limit {
          pending[path]?.limit = max(current, limit)
          pending[path]?.waiters[id] = continuation
          return
        }
        let token = UUID()
        let task = Task {
          let result: Result<UIImage?, Error>
          do {
            let data = try await load(path, client: client)
            try Task.checkCancellation()
            guard let request = pending[path], request.token == token else { return }
            result = .success(data.flatMap { thumbnail($0, limit: request.limit) })
          } catch { result = .failure(error) }
          guard pending[path]?.token == token, let request = pending.removeValue(forKey: path)
          else { return }
          if case .success(let image?) = result, let bitmap = image.cgImage {
            images.setObject(Entry(image, limit: request.limit), forKey: path as NSString,
                             cost: bitmap.bytesPerRow * bitmap.height)
          }
          for waiter in request.waiters.values { waiter.resume(with: result) }
        }
        pending[path] = Request(token: token, task: task, limit: limit, waiters: [id: continuation])
      }
    } onCancel: {
      Task { await self.cancel(path, id: id) }
    }
  }

  private func cancel(_ path: String, id: UUID) {
    pending[path]?.waiters.removeValue(forKey: id)?.resume(throwing: CancellationError())
    if pending[path]?.waiters.isEmpty == true { pending.removeValue(forKey: path)?.task.cancel() }
  }

  func cancelPending() {
    for path in Array(pending.keys) { cancelRequest(path) }
  }

  private func cancelRequest(_ path: String) {
    guard let request = pending.removeValue(forKey: path) else { return }
    request.task.cancel()
    for waiter in request.waiters.values { waiter.resume(throwing: CancellationError()) }
  }

  private func file(_ path: String) -> URL {
    directory.appending(path: SHA256.hash(data: Data(path.utf8)).map { String(format: "%02x", $0) }.joined())
  }

  func persist(_ path: String, client: AIOBooksClient) async throws {
    guard !path.isEmpty else { return }
    paths.insert(path)
    if !FileManager.default.fileExists(atPath: file(path).path) {
      _ = try await load(path, client: client)
    }
  }

  func update(_ covers: [String], client: AIOBooksClient, keeping: Set<String>,
              changed: @MainActor @Sendable (String) async -> Void) async {
    let next = Set(covers.filter { !$0.isEmpty })
    for path in paths.subtracting(next) { invalidate(path) }
    paths = next
    let generation = cacheGeneration
    for path in next.subtracting(keeping) {
      if Task.isCancelled || generation != cacheGeneration { return }
      let previous = try? Data(contentsOf: file(path))
      do {
        let data = try await load(path, client: client, refresh: true)
        if let data, data != previous {
          images.removeObject(forKey: path as NSString)
          await changed(path)
        }
      } catch ClientError.http(404, _) {
        if !Task.isCancelled, generation == cacheGeneration {
          invalidate(path)
          if previous != nil { await changed(path) }
        }
      } catch { }
    }
  }

  private func load(_ path: String, client: AIOBooksClient, refresh: Bool = false) async throws -> Data? {
    try Task.checkCancellation()
    if !refresh, paths.contains(path), let data = try? Data(contentsOf: file(path)) { return data }
    let generation = cacheGeneration
    let data: Data
    if let key = Int(path) {
      data = try await client.coverPreview(key: key).data
    } else if let url = URL(string: path), url.scheme == "https", url.host != client.server.url.host
    {
      // Apple's artwork host renders any size from the same address.
      let sharp = url.host?.hasSuffix("mzstatic.com") == true
        ? URL(string: path.replacingOccurrences(
          of: "/[0-9]+x[0-9]+(?=[^/]*$)", with: "/1200x1200", options: .regularExpression)) ?? url : url
      let (bytes, response) = try await external.data(from: sharp)
      guard (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
      data = bytes
    } else {
      var resource = try await client.resource(path)
      for _ in 0..<4 where resource.response.statusCode == 202 {
        let delay = resource.response.value(forHTTPHeaderField: "Retry-After").flatMap(Int.init) ?? 2
        try await Task.sleep(for: .seconds(min(15, max(1, delay))))
        resource = try await client.resource(path)
      }
      guard resource.response.statusCode == 200 else { return nil }
      data = resource.data
    }
    try Task.checkCancellation()
    guard CGImageSourceCreateWithData(data as CFData, nil) != nil else { return nil }
    if generation == cacheGeneration, paths.contains(path) {
      try data.write(to: file(path), options: .atomic)
    }
    return data
  }

  func store(_ data: Data, for path: String) throws {
    guard !path.isEmpty else { return }
    invalidate(path)
    paths.insert(path)
    try data.write(to: file(path), options: .atomic)
  }

  private func thumbnail(_ data: Data, limit: Int) -> UIImage? {
    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceShouldCacheImmediately: true,
      kCGImageSourceThumbnailMaxPixelSize: limit,
    ]
    guard let source = CGImageSourceCreateWithData(data as CFData, nil),
      let bitmap = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
      min(bitmap.width, bitmap.height) > 8
    else { return nil }
    return UIImage(cgImage: Self.trimmed(bitmap))
  }

  /// Cuts white, black or clear bars beside a cover, which would make it look smaller than the others.
  /// A picture that merely has a plain background keeps its edges.
  private static func trimmed(_ image: CGImage) -> CGImage {
    let scale = min(1, 240 / Double(max(image.width, image.height)))
    let width = Int(Double(image.width) * scale), height = Int(Double(image.height) * scale)
    guard width > 24, height > 24 else { return image }
    var pixels = [UInt8](repeating: 0, count: width * height * 4)
    let drawn = pixels.withUnsafeMutableBytes { raw -> Bool in
      guard let context = CGContext(
        data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
      else { return false }
      context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
      return true
    }
    guard drawn else { return image }

    func pixel(_ line: Int, _ place: Int, _ rows: Bool) -> [Int] {
      let start = (rows ? line * width + place : place * width + line) * 4
      return (0..<4).map { Int(pixels[start + $0]) }
    }
    /// Lines of one plain color from an edge, if a clear step to the picture follows them.
    func bar(_ rows: Bool, _ fromEnd: Bool) -> Int {
      let lines = rows ? height : width, length = rows ? width : height
      let edge = pixel(fromEnd ? lines - 1 : 0, length / 2, rows)
      let plain = edge[3] < 12 || edge[0...2].allSatisfy { $0 > 238 } || edge[0...2].allSatisfy { $0 < 16 }
      guard plain else { return 0 }
      func different(_ line: Int, by step: Int) -> Double {
        let count = (0..<length).count { place in
          zip(pixel(line, place, rows), edge).contains { abs($0 - $1) > step }
        }
        return Double(count) / Double(length)
      }
      for depth in 0..<(lines * 2 / 5) {
        let line = fromEnd ? lines - 1 - depth : depth
        guard different(line, by: 14) > 0.02 else { continue }
        // Scaling blurs the step over a line or two.
        let inside = min(lines - 1, max(0, fromEnd ? line - 2 : line + 2))
        return different(inside, by: 24) > 0.6 ? depth : 0
      }
      return 0
    }
    let sides = (bar(false, false), bar(false, true)), ends = (bar(true, false), bar(true, true))
    var frame = CGRect(x: 0, y: 0, width: width, height: height)
    if min(sides.0, sides.1) * 60 > width {
      frame.origin.x = CGFloat(sides.0 + 1)
      frame.size.width -= CGFloat(sides.0 + sides.1 + 2)
    }
    if min(ends.0, ends.1) * 60 > height {
      frame.origin.y = CGFloat(ends.0 + 1)
      frame.size.height -= CGFloat(ends.0 + ends.1 + 2)
    }
    guard frame.size != CGSize(width: width, height: height), (0.5...1.6).contains(frame.width / frame.height)
    else { return image }
    let x = CGFloat(image.width) / CGFloat(width), y = CGFloat(image.height) / CGFloat(height)
    return image.cropping(to: CGRect(x: frame.minX * x, y: frame.minY * y, width: frame.width * x,
                                     height: frame.height * y).integral) ?? image
  }
  func storageBytes() -> Int64 { Self.storageBytes(in: directory) }

  nonisolated static func storageBytes(in directory: URL, excluding name: String? = nil) -> Int64 {
    let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileAllocatedSizeKey]
    guard let files = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: Array(keys))
    else { return 0 }
    var bytes: Int64 = 0
    for case let file as URL in files {
      if file.deletingLastPathComponent().path == directory.path, file.lastPathComponent == name {
        files.skipDescendants()
        continue
      }
      if let values = try? file.resourceValues(forKeys: keys), values.isRegularFile == true {
        bytes += Int64(values.fileAllocatedSize ?? 0)
      }
    }
    return bytes
  }

  func clear() throws {
    cacheGeneration += 1
    cancelPending()
    images.removeAllObjects()
    palettes.removeAllObjects()
    for file in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
      try FileManager.default.removeItem(at: file)
    }
  }

  func invalidate(_ path: String) {
    try? FileManager.default.removeItem(at: file(path))
    cancelRequest(path)
    images.removeObject(forKey: path as NSString)
  }
}

struct CoverView: View {
  let path: String
  let title: String
  let author: String
  let kind: BookKind
  var source: String? = nil
  var natural = false
  var illuminate = false
  var pixelLimit = 800
  var fixedRatio: CGFloat? = nil
  var chapterID: String? = nil
  var fallback = ""
  @State private var tones: [Color] = []
  @Environment(AppModel.self) private var model
  @Environment(\.coverNamespace) private var zoom
  @Environment(\.reducedMotion) private var reduce
  @State private var loaded: (String, UIImage)?
  var body: some View {
    Group {
      if natural {
        // Keep the grid stable during decoding, but zoom from the bitmap's actual frame.
        Color.clear.aspectRatio(kind == .audio ? 1 : 0.65, contentMode: .fit)
          .overlay(alignment: .top) { art }
      } else {
        art
      }
    }
    .accessibilityElement(children: .ignore).accessibilityLabel(title + ", " + author)
    .preference(key: ArtworkLight.self, value: illuminate ? tones : [])
    .task(id: illuminate ? loaded?.1 : nil) {
      guard illuminate, let loaded, loaded.0 == path else { return }
      let colors = await model.covers.palette(image: loaded.1)
      if !Task.isCancelled { tones = colors.map(\.color) }
    }
    .onDisappear { loaded = nil }
    .task(id: artworkKey) {
      if loaded?.0 != path { loaded = nil; tones = [] }
      do {
        let local = chapterID.flatMap(model.local)
        var image: UIImage?
        if let local, let pick = artworkKey.pick,
           let cover = try? await local.page(file: pick.file, page: pick.page) {
          image = cover.inlineImage.flatMap { UIImage(data: $0) }
        }
        if image == nil { image = await loadArtwork(path) }
        if image == nil, let local, let page = try? await local.page(file: 0, page: 0) {
          image = page.inlineImage.flatMap { UIImage(data: $0) }
        }
        if image == nil, !fallback.isEmpty { image = await loadArtwork(fallback) }
        try Task.checkCancellation()
        withAnimation(reduce ? nil : .easeOut(duration: 0.22)) { loaded = image.map { (path, $0) } }
      } catch { model.expired(error) }
    }
  }

  private var artworkKey: ArtworkKey {
    ArtworkKey(path: path, version: model.coverVersions[path], fallback: fallback,
               fallbackVersion: model.coverVersions[fallback], offline: model.offline,
               pick: chapterID.flatMap { model.downloads.pendingChapterCovers[$0] })
  }

  private func loadArtwork(_ path: String) async -> UIImage? {
    if model.offline { return await model.covers.offlineImage(path, limit: pixelLimit) }
    return try? await model.covers.image(path, client: model.client, limit: pixelLimit)
  }

  private struct ArtworkKey: Equatable {
    let path: String
    let version: Int?
    let fallback: String
    let fallbackVersion: Int?
    let offline: Bool
    let pick: ChapterCoverPage?
  }

  @ViewBuilder private var art: some View {
    if let zoom, let source, !reduce {
      jacket.matchedTransitionSource(id: source, in: zoom)
    } else {
      jacket
    }
  }
  private var jacket: some View {
    let size = natural && loaded?.0 == path ? loaded?.1.size : nil
    let hue = Double(title.utf8.reduce(0) { ($0 * 31 + Int($1)) % 360 }) / 360
    return Rectangle().fill(
      LinearGradient(
        colors: [
          Color(hue: hue, saturation: 0.55, brightness: 0.62),
          Color(hue: hue, saturation: 0.78, brightness: 0.21),
        ], startPoint: .topLeading, endPoint: .bottomTrailing)
    )
    .aspectRatio(
      fixedRatio ?? size.map { $0.width / $0.height } ?? (kind == .audio ? 1 : 2 / 3), contentMode: .fit
    )
    .overlay {
      if let loaded, loaded.0 == path {
        Image(uiImage: loaded.1).resizable().scaledToFill()
      } else {
        VStack(spacing: 8) {
          Text(title).font(.headline).lineLimit(4)
          Capsule().frame(width: 24, height: 2)
          Text(author).font(.caption).lineLimit(2)
        }.minimumScaleFactor(0.55).foregroundStyle(.white).multilineTextAlignment(.center).padding(
          8)
      }
    }
    .clipShape(.rect(cornerRadius: 10))
    .overlay { RoundedRectangle(cornerRadius: 10).stroke(.white.opacity(0.15)) }
    .background { RoundedRectangle(cornerRadius: 10).fill(.black.opacity(0.18)).shadow(radius: 3, y: 2) }
  }
}
