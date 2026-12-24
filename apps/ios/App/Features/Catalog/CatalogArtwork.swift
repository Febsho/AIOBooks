import AIOBooksKit
import SwiftUI

struct CatalogCoverColor: Sendable {
  let hue: Double
  let saturation: Double
  let brightness: Double

  var color: Color { Color(hue: hue, saturation: saturation, brightness: brightness) }

  var readableOnDark: Self {
    let light = max(0.86, brightness)
    let targetLuminance = 0.23
    var saturation = min(0.95, max(0.42, self.saturation))
    func luminosity(_ saturation: Double) -> Double {
      let uiColor = UIColor(hue: hue, saturation: saturation, brightness: light, alpha: 1)
      var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
      uiColor.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
      func linear(_ channel: Double) -> Double {
        channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
      }
      return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }
    while saturation > 0.05 && luminosity(saturation) < targetLuminance { saturation -= 0.05 }
    return Self(hue: hue, saturation: max(0, saturation), brightness: light)
  }
}

enum CatalogArtwork {
  private struct Bucket {
    var x = 0.0
    var y = 0.0
    var saturation = 0.0
    var lightness = 0.0
    var score = 0.0
    var count = 0.0
  }

  static func image(
    _ primary: String, alternate: String, client: AIOBooksClient, covers: CoverCache, limit: Int = 800
  ) async throws -> UIImage? {
    let path = primary.isEmpty ? alternate : primary
    guard !path.isEmpty else { return nil }
    guard let previewKey = previewKey(path) else {
      return try await direct([alternate, path], client: client, covers: covers, limit: limit)
    }
    let base = "https://covers.openlibrary.org/b/id/\(previewKey)"
    let candidates = [base + "-M.jpg?default=false", alternate, Int(path) == nil ? path : base + "-L.jpg"]
    if let cached = await covers.cached(String(previewKey), limit: limit), cached.size.width >= 16 { return cached }
    for candidate in candidates where candidate != alternate && Int(candidate) == nil {
      if let cached = await covers.cached(candidate, limit: limit), cached.size.width >= 16 { return cached }
    }
    return try await withThrowingTaskGroup(of: ArtworkReply.self) { group in
      group.addTask {
        do {
          let image = try await covers.image(String(previewKey), client: client, limit: limit)
          return .preview(image.flatMap { $0.size.width >= 16 ? $0 : nil })
        }
        catch ClientError.unauthorized(let message) { throw ClientError.unauthorized(message) }
        catch { return .preview(nil) }
      }
      group.addTask {
        try await Task.sleep(for: .milliseconds(850))
        return .timeout
      }
      var directStarted = false
      defer { group.cancelAll() }
      for try await reply in group {
        try Task.checkCancellation()
        switch reply {
        case .preview(.some(let image)), .direct(.some(let image)):
          return image
        case .preview(nil), .timeout:
          if !directStarted {
            directStarted = true
            group.addTask { .direct(try await direct(candidates, client: client, covers: covers, limit: limit)) }
          }
        case .direct(nil):
          break
        }
      }
      return nil
    }
  }

  private enum ArtworkReply: Sendable {
    case preview(UIImage?)
    case direct(UIImage?)
    case timeout
  }

  private static func direct(
    _ paths: [String], client: AIOBooksClient, covers: CoverCache, limit: Int
  ) async throws -> UIImage? {
    var visited = Set<String>()
    for path in paths where !path.isEmpty && Int(path) == nil && visited.insert(path).inserted {
      try Task.checkCancellation()
      do {
        if let image = try await covers.image(path, client: client, limit: limit), image.size.width >= 16 {
          return image
        }
      } catch ClientError.unauthorized(let message) {
        throw ClientError.unauthorized(message)
      } catch {}
    }
    return nil
  }

  private static func previewKey(_ path: String) -> Int? {
    if let key = Int(path), key > 0 { return key }
    guard let url = URL(string: path), url.scheme == "https",
          url.host == "covers.openlibrary.org", url.path.hasPrefix("/b/id/") else { return nil }
    let parts = url.lastPathComponent.split(separator: "-")
    guard parts.count == 2, ["M.jpg", "L.jpg"].contains(parts[1]) else { return nil }
    return Int(parts[0])
  }

  static func extractColors(_ image: CGImage) -> [CatalogCoverColor] {
    let width = 32
    var pixels = [UInt8](repeating: 0, count: width * width * 4)
    let drawn = pixels.withUnsafeMutableBytes { raw -> Bool in
      guard let context = CGContext(
        data: raw.baseAddress, width: width, height: width, bitsPerComponent: 8,
        bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
      ) else { return false }
      context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: width))
      return true
    }
    guard drawn else { return [] }
    var buckets = [Bucket](repeating: Bucket(), count: 13)
    for index in stride(from: 0, to: pixels.count, by: 4) where pixels[index + 3] > 127 {
      let red = Double(pixels[index]) / 255
      let green = Double(pixels[index + 1]) / 255
      let blue = Double(pixels[index + 2]) / 255
      let high = max(red, green, blue)
      let low = min(red, green, blue)
      let delta = high - low
      let lightness = (high + low) / 2
      let saturation = delta > 0 ? delta / (1 - abs(2 * lightness - 1)) : 0
      let hue: Double
      if delta == 0 { hue = 0 }
      else if high == red { hue = ((green - blue) / delta + 6).truncatingRemainder(dividingBy: 6) }
      else if high == green { hue = (blue - red) / delta + 2 }
      else { hue = (red - green) / delta + 4 }
      let key = saturation < 0.14 ? 12 : Int((hue * 2).rounded()) % 12
      buckets[key].x += cos(hue * .pi / 3)
      buckets[key].y += sin(hue * .pi / 3)
      buckets[key].saturation += saturation
      buckets[key].lightness += lightness
      buckets[key].score += saturation < 0.14 ? 0.15 : 0.3 + saturation * (1 - abs(lightness - 0.5))
      buckets[key].count += 1
    }
    let best = buckets.filter { $0.count > 0 }.sorted { $0.score > $1.score }.prefix(3)
    guard let first = best.first else { return [] }
    return (0..<3).map { index in
      let bucket = index < best.count ? best[index] : first
      let h = (atan2(bucket.y, bucket.x) / (2 * .pi) + 1).truncatingRemainder(dividingBy: 1)
      let s = min(0.72, bucket.saturation / bucket.count)
      let l = max(0.16, min([0.40, 0.32, 0.22][index], bucket.lightness / bucket.count))
      let brightness = l + s * min(l, 1 - l)
      return CatalogCoverColor(hue: h, saturation: 2 * (1 - l / brightness), brightness: brightness)
    }
  }
}

struct CatalogCover: View {
  let book: Book
  var alternate = ""
  var source: String? = nil
  var palette: (([CatalogCoverColor]) -> Void)? = nil
  var illuminate = false
  var pixelLimit = 800
  var fixedRatio: CGFloat? = nil
  @State private var tones: [Color] = []

  @Environment(AppModel.self) private var model
  @Environment(Theme.self) private var theme
  @Environment(\.reducedMotion) private var reduce
  @Environment(\.coverNamespace) private var zoom
  @State private var displayed: UIImage?

  var body: some View {
    Group {
      if let zoom, let source, !reduce { artwork.matchedTransitionSource(id: source, in: zoom) }
      else { artwork }
    }
    .accessibilityHidden(true)
    .preference(key: ArtworkLight.self, value: illuminate ? tones : [])
    .task(id: illuminate ? displayed : nil) {
      guard illuminate, let displayed else { return }
      let colors = await model.covers.palette(image: displayed)
      if !Task.isCancelled { tones = colors.map(\.color) }
    }
    .onDisappear { displayed = nil }
    .task(id: [book.cover, alternate]) {
      tones = []
      displayed = nil
      palette?([])
      do {
        let image = try await CatalogArtwork.image(
          book.cover, alternate: alternate, client: model.client, covers: model.covers, limit: pixelLimit)
        try Task.checkCancellation()
        withAnimation(reduce ? nil : .easeOut(duration: 0.22)) { displayed = image }
        if let image, let palette {
          let colors = await model.covers.palette(image: image)
          try Task.checkCancellation()
          withAnimation(reduce ? nil : .easeOut(duration: 0.3)) { palette(colors) }
        }
      } catch { model.expired(error) }
    }
  }

  private var artwork: some View {
    let hue = Double(book.title.unicodeScalars.reduce(0) { ($0 + Int($1.value)) % 360 }) / 360
    return Rectangle()
      .fill(LinearGradient(
        colors: [Color(hue: hue, saturation: 0.48, brightness: 0.55), .black.opacity(0.95)],
        startPoint: .topLeading, endPoint: .bottomTrailing))
      .aspectRatio(fixedRatio ?? (book.kind == .audio ? 1 : 2 / 3), contentMode: .fit)
      .overlay {
        if let displayed {
          Image(uiImage: displayed).resizable().scaledToFill().transition(.opacity)
        } else {
          VStack(spacing: 8) {
            Text(book.title).font(.headline).lineLimit(4)
            Capsule().fill(theme.accent(book.kind)).frame(width: 22, height: 2)
            if !book.author.isEmpty { Text(book.author).font(.caption).lineLimit(2) }
          }
          .foregroundStyle(.white).multilineTextAlignment(.center)
          .minimumScaleFactor(0.55).padding(8)
        }
      }
      .clipShape(.rect(cornerRadius: 10))
      .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.primary.opacity(0.12)) }
      .background { RoundedRectangle(cornerRadius: 10).fill(.black.opacity(0.20)).shadow(radius: 3, y: 2) }
  }
}
