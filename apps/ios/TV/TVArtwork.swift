import AIOBooksKit
import SwiftUI

@MainActor enum TVImages {
  private static let external = URLSession(configuration: .ephemeral)
  private static let cache: NSCache<NSString, UIImage> = {
    let cache = NSCache<NSString, UIImage>()
    cache.totalCostLimit = 120_000_000
    return cache
  }()

  /// A cover is a preview number, a full address or a path on your server.
  static func image(_ path: String, client: AIOBooksClient) async -> UIImage? {
    guard !path.isEmpty else { return nil }
    if let cached = cache.object(forKey: path as NSString) { return cached }
    var candidates = [path]
    // A preview number may not be ready on the server. Open Library has the same picture.
    if Int(path) != nil { candidates.append("https://covers.openlibrary.org/b/id/\(path)-L.jpg") }
    for candidate in candidates {
      guard let data = await data(candidate, client: client),
            let image = UIImage(data: data), image.size.width >= 16 else { continue }
      let prepared = await image.byPreparingThumbnail(ofSize: fit(image.size, 800)) ?? image
      cache.setObject(prepared, forKey: path as NSString, cost: Int(prepared.size.width * prepared.size.height * 4))
      return prepared
    }
    return nil
  }

  private static func data(_ path: String, client: AIOBooksClient) async -> Data? {
    if let key = Int(path) { return try? await client.coverPreview(key: key, attempts: 6).data }
    if path.hasPrefix("https://"), let url = URL(string: path), url.host != client.server.url.host {
      // Catalog pictures come from their own hosts, without your session cookie.
      guard let (bytes, response) = try? await external.data(from: url),
            (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
      return bytes
    }
    return try? await client.resource(path).data
  }

  private static func fit(_ size: CGSize, _ limit: CGFloat) -> CGSize {
    let scale = min(1, limit / max(size.width, size.height, 1))
    return CGSize(width: size.width * scale, height: size.height * scale)
  }
}

struct TVCover: View {
  let path: String
  let title: String
  var ratio: CGFloat = 2.0 / 3
  @Environment(TVStore.self) private var store
  @State private var image: UIImage?

  var body: some View {
    Color.clear.aspectRatio(ratio, contentMode: .fit)
      .overlay {
        if let image {
          Image(uiImage: image).resizable().scaledToFill()
        } else {
          ZStack {
            LinearGradient(colors: [.indigo.opacity(0.5), .black], startPoint: .top, endPoint: .bottom)
            Text(title).font(.caption).multilineTextAlignment(.center).padding(12)
          }
        }
      }
      .clipShape(.rect(cornerRadius: 10))
      .task(id: path) {
        guard let client = store.client else { return }
        image = await TVImages.image(path, client: client)
      }
  }
}

extension LibraryItem {
  /// The same call the player designs make on the phone.
  @MainActor func artwork(pixelLimit: Int = 800, fixedRatio: CGFloat? = nil) -> TVCover {
    TVCover(path: cover, title: title, ratio: fixedRatio ?? (kind == .audio ? 1 : 2.0 / 3))
  }
}

extension BookKind {
  var tvRatio: CGFloat { self == .audio ? 1 : 2.0 / 3 }
}
