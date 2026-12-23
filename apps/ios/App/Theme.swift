import AIOBooksKit
import SwiftUI

struct Preferences: Codable {
  var accent = "", theme = "graphite", motion = "full", start = "Overview"
  var skip = "15", speed = "1", rewind = "0", turn = "flip"
  static func load() -> Self {
    guard let value = UserDefaults.standard.string(forKey: "aio.prefs") else { return Self() }
    return (try? JSONDecoder().decode(Self.self, from: Data(value.utf8))) ?? Self()
  }
}
@Observable @MainActor final class Theme {
  static let backgrounds = [
    "graphite": "#0e0e11", "black": "#000000", "midnight": "#0a0f1f", "forest": "#0a1411",
    "plum": "#150d18",
  ]
  static let accents = [
    "Automatic": "", "Peach": "#f7bd83", "Gold": "#ffd365", "Mint": "#94dfce", "Blue": "#8ab8ff",
    "Lilac": "#c6a4ff", "Rose": "#ff9bb3", "Coral": "#ff8f70", "Lime": "#a8e06c",
  ]
  var prefs = Preferences.load() {
    didSet {
      if let data = try? JSONEncoder().encode(prefs) {
        UserDefaults.standard.set(String(decoding: data, as: UTF8.self), forKey: "aio.prefs")
      }
    }
  }
  var language = UserDefaults.standard.string(forKey: "sourceLanguage") ?? "" {
    didSet { UserDefaults.standard.set(language, forKey: "sourceLanguage") }
  }
  func background(_ scheme: ColorScheme) -> Color {
    let hex = Self.backgrounds[prefs.theme] ?? "#0e0e11"
    return scheme == .dark ? Color(rgb: hex) : Color(rgb: hex, light: true)
  }
  func accent(_ kind: BookKind) -> Color {
    let automatic: [BookKind: String] = [.ebook: "#94dfce", .comic: "#ffd365", .manga: "#ffac9a"]
    return Color(rgb: prefs.accent.isEmpty ? automatic[kind] ?? "#f7bd83" : prefs.accent)
  }
}
extension Color {
  init(rgb: String, light: Bool = false) {
    let value =
      Int(rgb.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) ?? 0xf7bd83
    func channel(_ shift: Int) -> Double {
      let part = Double((value >> shift) & 255) / 255
      return light ? 0.94 + part * 0.45 : part
    }
    self.init(red: channel(16), green: channel(8), blue: channel(0))
  }
}
extension EnvironmentValues {
  @Entry var reducedMotion: Bool = false
  @Entry var coverNamespace: Namespace.ID? = nil
  @Entry var canvasColor: Color = .clear
}
extension Font {
  static let bookHeading = Font.system(.largeTitle, design: .serif, weight: .bold)
  static let shelfHeading = Font.title2.bold()
  static let bookCaption = Font.subheadline.weight(.semibold)
}
