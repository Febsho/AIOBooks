import Foundation
import os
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
    // SideStore appends the team to the group. The team is known even if no profile can be read.
    if let team = keychainDefault?.split(separator: ".").first { groups.append(groupID + "." + team) }
    var seen = Set<String>()
    return groups.filter { $0.hasPrefix("group.") && !$0.contains("*") && !$0.contains("$") && seen.insert($0).inserted }
  }

  private static let directories = candidates.compactMap {
    FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0)?
      .appending(path: "Continue", directoryHint: .isDirectory)
  }

  static var canShare: Bool { !directories.isEmpty || !sharedKeychainGroups.isEmpty }

  /// How the app and its widgets exchange data on this installation, for Settings.
  static var sharingMethod: String {
    !directories.isEmpty ? "App group" : !sharedKeychainGroups.isEmpty ? "Keychain" : "Unavailable"
  }

  private static var probe: [String: Any] { [
    kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "me.febsho.aiobooks.continue.group",
    kSecAttrAccount as String: "group", kSecReturnAttributes as String: true,
  ] }

  /// The access group iOS uses when none is named. Its prefix is the team that signed the app.
  private static var keychainDefault: String? {
    var result: CFTypeRef?
    var status = SecItemCopyMatching(probe as CFDictionary, &result)
    if status == errSecItemNotFound {
      let added: [String: Any] = [kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
      status = SecItemAdd(probe.merging(added) { _, value in value } as CFDictionary, &result)
    }
    guard status == errSecSuccess else { return nil }
    return (result as? [String: Any])?[kSecAttrAccessGroup as String] as? String
  }

  // Only groups that work are remembered: before the first unlock every lookup fails.
  private static let foundGroups = OSAllocatedUnfairLock<[String]>(initialState: [])

  /// Every group this process may use. The widget can be signed with other rights, so one alone is not enough.
  private static var sharedKeychainGroups: [String] {
    let known = foundGroups.withLock { $0 }
    if !known.isEmpty { return known }
    var candidates: [String] = []
    if let main = keychainDefault, let dot = main.firstIndex(of: ".") {
      let prefix = String(main[...dot])
      let base = (Bundle.main.bundleIdentifier ?? "")
        .replacingOccurrences(of: #"\.continue(?=\.|$)"#, with: "", options: .regularExpression)
      // Signing tools replace everything before the first dot, which cut "me" off in older releases.
      // Some sign with the wildcard of the profile, which is then a group of its own.
      candidates = [prefix + "me.febsho.aiobooks.shared", prefix + base + ".shared",
                    prefix + "febsho.aiobooks.shared", prefix + "*"]
    }
    let config = Bundle.main.object(forInfoDictionaryKey: "AIOBooksKeychainGroup") as? String
    var seen = Set<String>()
    let groups = ([config].compactMap { $0 } + candidates).filter { group in
      guard seen.insert(group).inserted, !group.contains("$"), group.contains(".") else { return false }
      var request = probe
      request[kSecAttrAccessGroup as String] = group
      let code = SecItemCopyMatching(request as CFDictionary, nil)
      return code == errSecSuccess || code == errSecItemNotFound
    }
    foundGroups.withLock { $0 = groups }
    return groups
  }

  private static func queries(_ key: String) -> [[String: Any]] {
    sharedKeychainGroups.map { group in
      [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "me.febsho.aiobooks.continue",
       kSecAttrAccount as String: key, kSecAttrAccessGroup as String: group]
    }
  }

  private static func data(_ key: String) -> Data? {
    for directory in directories {
      if let data = try? Data(contentsOf: directory.appending(path: key)) { return data }
    }
    for var request in queries(key) {
      request[kSecReturnData as String] = true
      var result: CFTypeRef?
      if SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess, let data = result as? Data { return data }
    }
    return nil
  }

  static func read() -> [Self] {
    guard let bytes = data("snapshot") else { return [] }
    return (try? PropertyListDecoder().decode([Self].self, from: bytes)) ?? []
  }

  /// Writes to every place that works, because the widget may be signed with fewer rights than the app.
  static func write(_ data: Data, key: String) -> Bool {
    var saved = false
    for directory in directories {
      do {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: directory.appending(path: key), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        saved = true
      } catch { }
    }
    let attributes: [String: Any] = [kSecValueData as String: data,
      kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
    for request in queries(key) {
      var status = SecItemUpdate(request as CFDictionary, attributes as CFDictionary)
      if status == errSecItemNotFound {
        status = SecItemAdd(request.merging(attributes) { _, value in value } as CFDictionary, nil)
      }
      if status == errSecSuccess { saved = true }
    }
    return saved
  }

  static func store(_ books: [Self], replacing old: [Self]) -> Bool {
    guard let bytes = try? PropertyListEncoder().encode(books), write(bytes, key: "snapshot") else { return false }
    for key in Set(old.map(\.source)).subtracting(books.map(\.source)) where !key.isEmpty {
      for directory in directories { try? FileManager.default.removeItem(at: directory.appending(path: key)) }
      for request in queries(key) { SecItemDelete(request as CFDictionary) }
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
