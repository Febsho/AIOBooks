import AIOBooksKit
import SwiftUI

struct Preferences: Encodable {
  var accent = "", theme = "graphite", motion = "full", start = "Overview"
  var skip = "15", speed = "1", rewind = "0", turn = "flip"
  var covers = "medium", textSize = "medium", sleep = "0"
  var discoveryKind = "audio", discoveryLanguage = "", searchLanguage = ""
  var shortTitles = true, haptics = true
  var homeStats = true, homeGoal = true, homeRecent = true, homeWishlist = true
  var hideOwned = false, awake = true, notifyAuthors = true, wifiOnly = false
  var skipSilence = false, onlineChapters = true, autoPickSource = false
  /// What lies around a page: "dark" or the "paper" colour.
  var readerSurround = "dark"
  var player = "classic", backdrop = "off", backdropWhere = "overview"

  var coverScale: Double { covers == "small" ? 0.78 : covers == "large" ? 1.28 : 1 }
  var readerFont: Int { textSize == "small" ? 14 : textSize == "large" ? 20 : 17 }

  @MainActor private static var loaded: (json: String, prefs: Self)?

  @MainActor static func load() -> Self {
    let defaults = UserDefaults.standard
    let json = defaults.string(forKey: "aio.prefs") ?? "{}"
    if let loaded, loaded.json == json { return loaded.prefs }
    let prefs = parse(json, legacy: defaults) ?? Self()
    loaded = (json, prefs)
    return prefs
  }

  @MainActor static func parse(_ json: String, legacy: UserDefaults? = nil) -> Self? {
    guard let fields = try? JSONDecoder().decode([String: JSONValue].self, from: Data(json.utf8))
    else { return nil }
    var result = Self()
    func option(_ key: String, _ allowed: [String], _ fallback: String) -> String {
      guard case let .string(value) = fields[key], allowed.contains(value) else { return fallback }
      return value
    }
    func toggle(_ key: String, _ fallback: Bool, legacyKey: String? = nil) -> Bool {
      if case let .bool(value) = fields[key] { return value }
      if case let .string(value) = fields[key], let bool = Bool(value) { return bool }
      if fields[key] == nil, let legacyKey, let value = legacy?.object(forKey: legacyKey) as? Bool {
        return value
      }
      return fallback
    }
    if case let .string(accent) = fields["accent"],
       accent.range(of: "^#[0-9a-fA-F]{6}$", options: .regularExpression) != nil {
      result.accent = accent.lowercased()
    }
    if fields["discoveryLanguage"] == nil, let value = legacy?.string(forKey: "aio.discoveryLanguage"),
       ["de", "en", "fr"].contains(value) {
      result.discoveryLanguage = value
    }
    result.theme = option("theme", Array(Theme.backgrounds.keys), result.theme)
    result.motion = option("motion", ["full", "reduced"], result.motion)
    result.start = option("start", ["Overview", "My Library", "Discovery", "Statistics"], result.start)
    result.skip = option("skip", ["10", "15", "30", "45"], result.skip)
    result.speed = option("speed", ["0.8", "1", "1.15", "1.25", "1.5", "1.75", "2"], result.speed)
    result.rewind = option("rewind", ["0", "5", "10", "30"], result.rewind)
    result.turn = option("turn", ["flip", "fade", "none"], result.turn)
    result.readerSurround = option("readerSurround", ["dark", "paper"], result.readerSurround)
    result.player = option("player", PlayerDesign.allCases.map(\.rawValue), result.player)
    result.backdrop = option("backdrop", BackdropStyle.allCases.map(\.rawValue), result.backdrop)
    result.backdropWhere = option("backdropWhere", ["overview", "everywhere"], result.backdropWhere)
    result.covers = option("covers", ["small", "medium", "large"], result.covers)
    result.textSize = option("textSize", ["small", "medium", "large"], result.textSize)
    result.sleep = option("sleep", ["0", "15", "30", "45", "60"], result.sleep)
    result.discoveryKind = option("discoveryKind", CatalogKinds.all.map(\.rawValue), result.discoveryKind)
    result.discoveryLanguage = option("discoveryLanguage", ["", "de", "en", "fr"], result.discoveryLanguage)
    result.searchLanguage = option("searchLanguage", ["", "de", "en", "fr"], result.searchLanguage)
    result.shortTitles = toggle("shortTitles", result.shortTitles)
    result.haptics = toggle("haptics", result.haptics)
    result.homeStats = toggle("homeStats", result.homeStats)
    result.homeGoal = toggle("homeGoal", result.homeGoal)
    result.homeRecent = toggle("homeRecent", result.homeRecent)
    result.homeWishlist = toggle("homeWishlist", result.homeWishlist)
    result.hideOwned = toggle("hideOwned", result.hideOwned)
    result.awake = toggle("awake", result.awake)
    result.notifyAuthors = toggle("notifyAuthors", result.notifyAuthors)
    result.wifiOnly = toggle("wifiOnly", result.wifiOnly)
    result.skipSilence = toggle("skipSilence", result.skipSilence, legacyKey: SilenceScan.preference)
    result.onlineChapters = toggle("onlineChapters", result.onlineChapters, legacyKey: ChapterLookup.preference)
    result.autoPickSource = toggle("autoPickSource", result.autoPickSource)
    return result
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
  var artworkAccent: CatalogCoverColor?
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
  var languageFallback = UserDefaults.standard.string(forKey: "sourceLanguageFallback") ?? "" {
    didSet { UserDefaults.standard.set(languageFallback, forKey: "sourceLanguageFallback") }
  }
  func background(_ scheme: ColorScheme) -> Color {
    let hex = Self.backgrounds[prefs.theme] ?? "#0e0e11"
    return scheme == .dark ? Color(rgb: hex) : Color(rgb: hex, light: true)
  }
  func accent(_ kind: BookKind) -> Color {
    if prefs.accent.isEmpty, let artworkAccent { return artworkAccent.color }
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
  /// The tint of the app. `Color.accentColor` turns system blue inside sheets.
  @Entry var accent: Color = Color(rgb: "#f7bd83")
}
extension Font {
  static let bookHeading = Font.system(.largeTitle, design: .serif, weight: .bold)
  static let shelfHeading = Font.title2.bold()
  static let bookCaption = Font.subheadline.weight(.semibold)
}
