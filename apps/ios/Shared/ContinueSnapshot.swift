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
  var playing: Bool?
  var url: URL? { URL(string: "aiobooks://continue/\(token)") }
  var cover: Data? { hue == nil ? nil : Self.data(source) }

  private static let groupID = "group.me.febsho.aiobooks"

  // The Info.plist supplies configured groups. A provisioned re-sign may supply different IDs.
  // The container lookup is authoritative, so wildcard grants and unexpanded build settings are ignored.
  private static var candidates: [String] {
    let bundle = Bundle.main
    let parent = Bundle(url: bundle.bundleURL.deletingLastPathComponent().deletingLastPathComponent())
    let applications = [bundle, parent].compactMap { $0 }
    var groups: [String] = []
    for application in applications {
      for key in ["AIOBooksAppGroups", "com.apple.security.application-groups", "AIOBooksAppGroup"] {
        let value = application.object(forInfoDictionaryKey: key)
        groups += value as? [String] ?? (value as? String).map { [$0] } ?? []
      }
      if let provision = application.url(forResource: "embedded", withExtension: "mobileprovision"),
         let bytes = try? Data(contentsOf: provision),
         let start = bytes.range(of: Data("<?xml".utf8)) ?? bytes.range(of: Data("<plist".utf8)),
         let end = bytes.range(of: Data("</plist>".utf8), in: start.lowerBound..<bytes.endIndex),
         let plist = try? PropertyListSerialization.propertyList(
           from: bytes[start.lowerBound..<end.upperBound], format: nil) as? [String: Any],
         let entitlements = plist["Entitlements"] as? [String: Any] {
        let allowed = entitlements["com.apple.security.application-groups"] as? [String] ?? []
        groups += allowed.filter { $0.localizedCaseInsensitiveContains("aiobooks") }
        if let teams = plist["TeamIdentifier"] as? [String] {
          groups += teams.map { groupID + "." + $0 }
        }
      }
      if let id = application.bundleIdentifier {
        let app = id.replacingOccurrences(of: #"\.continue(?=\.|$)"#, with: "", options: .regularExpression)
        groups += ["group." + app, "group." + app + ".shared"]
      }
    }
    groups.append(groupID)
    var seen = Set<String>()
    return groups.filter { $0.hasPrefix("group.") && !$0.contains("*") && !$0.contains("$") && seen.insert($0).inserted }
  }

  private static let directory = candidates.lazy.compactMap {
    FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0)
  }.first?.appending(path: "Continue", directoryHint: .isDirectory)

  static var canShare: Bool { directory != nil || sharedKeychainGroup != nil }

  private static let sharedKeychainGroup: String? = {
    let config = Bundle.main.object(forInfoDictionaryKey: "AIOBooksKeychainGroup") as? String
    let built = Bundle.main.object(forInfoDictionaryKey: "AppIdentifierPrefix") as? String
    var candidates = [config, built.map { $0 + "me.febsho.aiobooks.shared" }].compactMap { $0 }
    let bundle = Bundle.main.bundleIdentifier ?? ""
    let base = bundle.replacingOccurrences(of: #"\.continue(?=\.|$)"#, with: "", options: .regularExpression)
    let probe: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "me.febsho.aiobooks.continue.group",
      kSecAttrAccount as String: "group", kSecReturnAttributes as String: true,
    ]
    var result: CFTypeRef?
    var status = SecItemCopyMatching(probe as CFDictionary, &result)
    if status == errSecItemNotFound {
      status = SecItemAdd(probe as CFDictionary, &result)
    }
    if status == errSecSuccess, let group = (result as? [String: Any])?[kSecAttrAccessGroup as String] as? String,
       let dot = group.firstIndex(of: ".") {
      let prefix = String(group[...dot])
      candidates += [prefix + base + ".shared", prefix + "me.febsho.aiobooks.shared"]
      if group.contains(".shared") { candidates.insert(group, at: 0) }
    }
    return candidates.first { group in
      guard !group.contains("$"), group.contains(".") else { return false }
      var request = probe
      request[kSecAttrAccessGroup as String] = group
      let code = SecItemCopyMatching(request as CFDictionary, nil)
      return code == errSecSuccess || code == errSecItemNotFound
    }
  }()

  private static func query(_ key: String) -> [String: Any]? {
    guard let group = sharedKeychainGroup else { return nil }
    return [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "me.febsho.aiobooks.continue",
            kSecAttrAccount as String: key, kSecAttrAccessGroup as String: group]
  }

  private static func data(_ key: String) -> Data? {
    if let directory, let data = try? Data(contentsOf: directory.appending(path: key)) { return data }
    guard var request = query(key) else { return nil }
    request[kSecReturnData as String] = true
    var result: CFTypeRef?
    guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess else { return nil }
    return result as? Data
  }

  static func read() -> [Self] {
    guard let bytes = data("snapshot") else { return [] }
    return (try? PropertyListDecoder().decode([Self].self, from: bytes)) ?? []
  }

  static func write(_ data: Data, key: String) -> Bool {
    if let directory {
      do {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: directory.appending(path: key), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        return true
      } catch { }
    }
    guard let request = query(key) else { return false }
    let attributes: [String: Any] = [kSecValueData as String: data,
      kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
    let status = SecItemUpdate(request as CFDictionary, attributes as CFDictionary)
    if status == errSecItemNotFound {
      return SecItemAdd(request.merging(attributes) { _, value in value } as CFDictionary, nil) == errSecSuccess
    }
    return status == errSecSuccess
  }

  static func store(_ books: [Self], replacing old: [Self]) -> Bool {
    guard let bytes = try? PropertyListEncoder().encode(books), write(bytes, key: "snapshot") else { return false }
    for key in Set(old.map(\.source)).subtracting(books.map(\.source)) where !key.isEmpty {
      if let directory { try? FileManager.default.removeItem(at: directory.appending(path: key)) }
      if let request = query(key) { SecItemDelete(request as CFDictionary) }
    }
    return true
  }
}

enum WidgetSelection: String, CaseIterable {
  case listening = "Listening", reading = "Reading"

  var title: String { "Continue " + rawValue }
  var formats: [ContinueSnapshot.Format] {
    self == .listening ? [.audio] : [.ebook, .comic, .manga, .other]
  }

  func visible(_ books: [ContinueSnapshot]) -> [ContinueSnapshot] {
    Array(books.lazy.filter { formats.contains($0.format) }.prefix(1))
  }
}
