import AIOBooksKit
import SwiftUI

@MainActor enum TVImages {
  private static let cache: NSCache<NSString, UIImage> = {
    let cache = NSCache<NSString, UIImage>()
    cache.totalCostLimit = 120_000_000
    return cache
  }()

  /// A cover is a preview number, a full address or a path on your server.
  static func image(_ path: String, client: AIOBooksClient) async -> UIImage? {
    guard !path.isEmpty else { return nil }
    if let cached = cache.object(forKey: path as NSString) { return cached }
    do {
      let data: Data
      if let key = Int(path) { data = try await client.coverPreview(key: key).data }
      else if path.hasPrefix("http"), let url = URL(string: path) { data = try await client.artwork(url: url).data }
      else { data = try await client.resource(path).data }
      guard let image = UIImage(data: data), image.size.width >= 16 else { return nil }
      let prepared = await image.byPreparingThumbnail(ofSize: fit(image.size, 800)) ?? image
      cache.setObject(prepared, forKey: path as NSString, cost: Int(prepared.size.width * prepared.size.height * 4))
      return prepared
    } catch {
      return nil
    }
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
