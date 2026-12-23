import Foundation
import Security

struct ContinueSnapshot: Codable, Equatable, Sendable {
  enum Format: String, Codable {
    case audio = "Audiobook", ebook = "E-book", comic = "Comic", manga = "Manga", other = "Book"

    var icon: String {
      switch self {
      case .audio: "headphones"
      case .comic, .manga: "rectangle.split.2x2"
      default: "book.fill"
      }
    }
  }

  let token: String
  let title: String
  let author: String
  let format: Format
  let percent: Int
  let remaining: String?
  let source: String
  var hue: Double?
  var url: URL? { URL(string: "aiobooks://continue/\(token)") }
  var cover: Data? { hue == nil ? nil : Self.data(source) }

  // A sideloaded build is signed after compiling, so its team prefix is only known at run time:
  // the keychain names it in the access group of any item this process adds.
  private static let prefix: String = {
    if let built = Bundle.main.object(forInfoDictionaryKey: "AppIdentifierPrefix") as? String, !built.isEmpty {
      return built
    }
    var request: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: "me.febsho.aiobooks.prefix",
      kSecAttrAccount as String: "prefix",
      kSecReturnAttributes as String: true,
    ]
    var result: AnyObject?
    var status = SecItemCopyMatching(request as CFDictionary, &result)
    if status == errSecItemNotFound {
      request[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
      status = SecItemAdd(request as CFDictionary, &result)
    }
    guard status == errSecSuccess,
      let group = (result as? [String: Any])?[kSecAttrAccessGroup as String] as? String,
      let dot = group.firstIndex(of: ".") else { return "" }
    return String(group[...dot])
  }()

  // Keep the index small and avoid rewriting JPEGs on progress changes.
  private static func query(_ key: String? = nil) -> [String: Any] {
    var query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: "me.febsho.aiobooks.continue",
    ]
    if let key { query[kSecAttrAccount as String] = key }
    if !prefix.isEmpty {
      query[kSecAttrAccessGroup as String] = prefix + "me.febsho.aiobooks.shared"
    }
    return query
  }

  private static func data(_ key: String) -> Data? {
    var request = query(key)
    request[kSecReturnData as String] = true
    var result: AnyObject?
    guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess else { return nil }
    return result as? Data
  }

  static func read() -> [Self] {
    guard let bytes = data("snapshot") else { return [] }
    return (try? PropertyListDecoder().decode([Self].self, from: bytes)) ?? []
  }

  static func write(_ data: Data, key: String) -> Bool {
    let attributes: [String: Any] = [
      kSecValueData as String: data,
      kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
    ]
    let request = query(key)
    let status = SecItemUpdate(request as CFDictionary, attributes as CFDictionary)
    if status == errSecItemNotFound {
      return SecItemAdd(request.merging(attributes) { _, new in new } as CFDictionary, nil) == errSecSuccess
    }
    return status == errSecSuccess
  }

  static func store(_ books: [Self], replacing old: [Self]) -> Bool {
    if books.isEmpty {
      return SecItemDelete(query() as CFDictionary) == errSecSuccess
    }
    guard let bytes = try? PropertyListEncoder().encode(books), write(bytes, key: "snapshot")
    else { return false }
    for key in Set(old.map(\.source)).subtracting(books.map(\.source)) where !key.isEmpty {
      SecItemDelete(query(key) as CFDictionary)
    }
    return true
  }
}

enum WidgetSelection: String, CaseIterable {
  case latest = "Continue", listening = "Listening", reading = "Reading"
  case comics = "Comics & Manga", shelf = "Shelf"

  var formats: [ContinueSnapshot.Format] {
    switch self {
    case .listening: [.audio]
    case .reading: [.ebook]
    case .comics: [.comic, .manga]
    default: [.audio, .ebook, .comic, .manga, .other]
    }
  }

  func visible(_ books: [ContinueSnapshot]) -> [ContinueSnapshot] {
    Array(books.lazy.filter { formats.contains($0.format) }.prefix(self == .shelf ? 6 : 1))
  }
}
