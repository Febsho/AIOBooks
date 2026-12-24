import AIOBooksKit
import Foundation

/// The browser stores each reader control separately, while iOS stores one record per format.
enum SettingsBackupReader {
  private struct Choice {
    let web: String
    let native: String
    let values: [String: String]
  }

  private static let choices = [
    Choice(web: "spread", native: "layout", values: ["1": "Single", "2": "Double", "cover": "Cover + pairs"]),
    Choice(web: "readZoom", native: "size", values: ["fit": "Fit page", "width": "Fit width", "large": "Enlarge"]),
    Choice(web: "paperTone", native: "tone", values: ["original": "Original", "warm": "Warm", "night": "Night"]),
    Choice(web: "turn", native: "turn", values: ["flip": "flip", "fade": "fade", "none": "none"])
  ]
  private static let formats = [BookKind.ebook, .comic, .manga, .audio]

  static func export(accountID: String, profileKey: String, into backup: inout [String: String]) {
    for kind in formats {
      let key = "aio.media." + accountID + "." + kind.rawValue
      guard let data = UserDefaults.standard.data(forKey: key),
            let fields = try? JSONDecoder().decode([String: JSONValue].self, from: data) else { continue }
      let prefix = "aio.reader." + profileKey + "." + kind.rawValue + "."
      for choice in choices {
        guard case let .string(value) = fields[choice.native] else {
          backup[prefix + choice.web] = nil
          continue
        }
        backup[prefix + choice.web] = choice.values.first(where: { $0.value == value })?.key
      }
      if case let .integer(font) = fields["font"] { backup[prefix + "textSize"] = String(font) }
      if case let .bool(rtl) = fields["rtl"] { backup[prefix + "readDirection"] = rtl ? "rtl" : "ltr" }
      if case let .bool(edges) = fields["edges"] { backup[prefix + "tapEdges"] = edges ? "yes" : "no" }
      if case let .bool(preload) = fields["preload"] { backup[prefix + "preload"] = preload ? "on" : "off" }
    }
  }

  static func restore(_ backup: [String: String], accountID: String, profileKey: String) throws {
    let defaults = UserDefaults.standard
    for kind in formats {
      let prefix = "aio.reader." + profileKey + "." + kind.rawValue + "."
      guard backup.keys.contains(where: { $0.hasPrefix(prefix) }) else { continue }
      let key = "aio.media." + accountID + "." + kind.rawValue
      let existing = defaults.data(forKey: key).flatMap {
        try? JSONDecoder().decode([String: JSONValue].self, from: $0)
      }
      var fields: [String: JSONValue] = existing ?? [
        "layout": .string("Single"), "size": .string("Fit page"), "tone": .string("Original"),
        "font": .integer(17), "rtl": .bool(kind == .manga), "edges": .bool(true), "preload": .bool(true)
      ]
      for choice in choices {
        if let web = backup[prefix + choice.web], let native = choice.values[web] {
          fields[choice.native] = .string(native)
        }
      }
      if let value = backup[prefix + "textSize"], let number = Int64(value), [14, 17, 20, 24].contains(number) {
        fields["font"] = .integer(number)
      }
      if let direction = backup[prefix + "readDirection"], ["rtl", "ltr"].contains(direction) {
        fields["rtl"] = .bool(direction == "rtl")
      }
      if let edges = backup[prefix + "tapEdges"], ["yes", "no"].contains(edges) {
        fields["edges"] = .bool(edges == "yes")
      }
      if let preload = backup[prefix + "preload"], ["on", "off"].contains(preload) {
        fields["preload"] = .bool(preload == "on")
      }
      defaults.set(try JSONEncoder().encode(fields), forKey: key)
    }
  }
}
