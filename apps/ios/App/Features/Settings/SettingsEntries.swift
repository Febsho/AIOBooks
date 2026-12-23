import AIOBooksKit
import SwiftUI

struct SettingsView: View {
  @State private var clearCache = false
  @State private var resetSettings = false
  @State private var coverBytes: Int64 = 0
  @State private var downloadBytes: Int64 = 0
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @Environment(Theme.self) private var theme
  var body: some View {
    @Bindable var theme = theme
    @Bindable var model = model
    Form {
      Section("Appearance") {
        SettingsSwatches(
          title: "Background",
          swatches: ["graphite", "black", "midnight", "forest", "plum"].map {
            SettingsSwatch(value: $0, name: $0.capitalized, color: Color(rgb: Theme.backgrounds[$0] ?? ""))
          },
          selection: $theme.prefs.theme
        )
        SettingsSwatches(
          title: "Accent colour",
          swatches: ["Automatic", "Peach", "Gold", "Mint", "Blue", "Lilac", "Rose", "Coral", "Lime"].map {
            let code = Theme.accents[$0] ?? ""
            return SettingsSwatch(value: code, name: $0,
                                  color: code.isEmpty ? theme.accent(model.category) : Color(rgb: code))
          },
          selection: $theme.prefs.accent
        )
        ColorPicker(
          "Own colour",
          selection: Binding(
            get: { theme.accent(model.category) },
            set: { color in
              var r: CGFloat = 0
              var g: CGFloat = 0
              var b: CGFloat = 0
              var a: CGFloat = 0
              if UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a) {
                theme.prefs.accent = String(
                  format: "#%02x%02x%02x", channel(r), channel(g), channel(b))
              }
            }), supportsOpacity: false)
          .accessibilityAddTraits(Theme.accents.values.contains(theme.prefs.accent) ? [] : .isSelected)
        Picker("Animations", selection: $theme.prefs.motion) {
          Text("Full").tag("full")
          Text("Reduced").tag("reduced")
        }
        picker("Cover size", $theme.prefs.covers, Self.sizes)
        Toggle("Short titles", isOn: $theme.prefs.shortTitles)
        Toggle("Haptics", isOn: $theme.prefs.haptics)
        Picker("Start page", selection: $theme.prefs.start) {
          ForEach(AppTab.allCases.filter { $0 != .search }, id: \.self) { Text($0.rawValue).tag($0.rawValue) }
        }
      }
      Section("Overview") {
        Toggle("Statistics", isOn: $theme.prefs.homeStats)
        Toggle("Yearly goal", isOn: $theme.prefs.homeGoal)
        Toggle("Recently added", isOn: $theme.prefs.homeRecent)
        Toggle("Wishlist", isOn: $theme.prefs.homeWishlist)
      }
      Section("Discovery") {
        picker("Start category", $theme.prefs.discoveryKind, CatalogKinds.all.map {
          ($0.rawValue, CatalogKinds.singular($0))
        })
        picker("Language", $theme.prefs.discoveryLanguage, DiscoveryLanguageMenu.options)
        Toggle("Hide titles in my library", isOn: $theme.prefs.hideOwned)
        Picker("Source language", selection: $theme.language) {
          ForEach(Self.languages, id: \.0) { Text($0.1).tag($0.0) }
        }
        SavedSettingsRows()
      }
      Section("Listening") {
        Toggle("Skip silence", isOn: $theme.prefs.skipSilence)
        picker("Skip buttons", $theme.prefs.skip, ["10", "15", "30", "45"].map { ($0, $0 + " sec") })
        picker("Playback speed", $theme.prefs.speed, ["0.8", "1", "1.15", "1.25", "1.5", "1.75", "2"].map { ($0, $0 + "×") })
        picker("Rewind after a pause", $theme.prefs.rewind, [("0", "Off"), ("5", "5 sec"), ("10", "10 sec"), ("30", "30 sec")],
               hint: "When you resume after 30 seconds or more")
        Toggle("Look up chapters online", isOn: $theme.prefs.onlineChapters)
        picker("Default sleep timer", $theme.prefs.sleep,
               [("0", "Off")] + ["15", "30", "45", "60"].map { ($0, $0 + " min") },
               hint: "Starts by itself from 10 PM to 5 AM")
      }
      Section("Reading") {
        picker("Page turn", $theme.prefs.turn, [("flip", "Curl"), ("fade", "Fade"), ("none", "Instant")],
               hint: "For titles you have not set yourself")
        Toggle("Keep screen on while reading", isOn: $theme.prefs.awake)
        picker("Default text size", $theme.prefs.textSize, Self.sizes)
      }
      Section("Goals") {
        Picker("Daily goal", selection: $model.goal) {
          ForEach(ActivityHistory.goalMinutes, id: \.self) { Text("\($0) min").tag($0) }
        }
        YearGoalButton { goal in
          LabeledContent("Yearly goal", value: goal == 0 ? "Off" : "\(goal) " + (goal == 1 ? "book" : "books"))
            .foregroundStyle(Color.primary)
        }
      }
      Section("Notifications") {
        Toggle("New books from followed authors", isOn: $theme.prefs.notifyAuthors)
      }
      Section("Storage") {
        LabeledContent("Downloads", value: ByteCountFormatter.string(fromByteCount: downloadBytes, countStyle: .file))
        LabeledContent("Cached covers", value: ByteCountFormatter.string(fromByteCount: coverBytes, countStyle: .file))
        Button("Clear cover cache") { clearCache = true }
        Toggle("Wi-Fi only downloads", isOn: $theme.prefs.wifiOnly)
      }
      Section("Account and data") {
        NavigationLink(value: Route.sync) { Label("Sync", systemImage: "arrow.triangle.2.circlepath") }
        NavigationLink(value: Route.trackers) { Label("Tracking", systemImage: "books.vertical") }
        NavigationLink(value: Route.connections) { Label("Connections", systemImage: "network") }
        NavigationLink(value: Route.backup) { Label("Backup", systemImage: "archivebox") }
        Button("Reset settings to defaults", role: .destructive) { resetSettings = true }
      }
      UpdateSection()
    }
    .settingsPage("Settings")
    .task {
      coverBytes = await model.covers.storageBytes()
      let root = URL.applicationSupportDirectory.appending(path: model.accountID).appending(path: "offline")
      downloadBytes = await Task.detached(priority: .utility) {
        CoverCache.storageBytes(in: root, excluding: "covers")
      }.value
    }
    .confirmationDialog("Clear cover cache?", isPresented: $clearCache, titleVisibility: .visible) {
      Button("Clear cover cache", role: .destructive) {
        Task {
          do { try await model.covers.clear(); coverBytes = await model.covers.storageBytes() }
          catch { model.report(error) }
        }
      }
    }
    .confirmationDialog("Reset settings to defaults?", isPresented: $resetSettings, titleVisibility: .visible) {
      Button("Reset settings", role: .destructive) {
        Task {
          if (model.saved.state?.yearGoal ?? 0) > 0 {
            guard await model.saved.update(.goal(0), model: model) else { return }
          }
          theme.prefs = Preferences()
          theme.language = ""
          model.goal = ActivityHistory.defaultGoalMinutes
        }
      }
    }
  }

  private static let sizes = ["small", "medium", "large"].map { ($0, $0.capitalized) }
  static let languages = CatalogLanguages.options

  private func channel(_ component: CGFloat) -> Int {
    component.isFinite ? Int((min(1, max(0, component)) * 255).rounded()) : 0
  }

  private func picker(_ title: String, _ selection: Binding<String>, _ options: [(String, String)],
                      hint: String? = nil) -> some View {
    Picker(selection: selection) {
      ForEach(options, id: \.0) { Text($0.1).tag($0.0) }
    } label: {
      VStack(alignment: .leading) {
        Text(title)
        if let hint { Text(hint).font(.footnote).foregroundStyle(.secondary) }
      }
    }
  }
}

private struct SettingsSwatch: Identifiable {
  let value: String
  let name: String
  let color: Color
  var id: String { value }
}

private struct SettingsSwatches: View {
  let title: String
  let swatches: [SettingsSwatch]
  @Binding var selection: String
  @Environment(\.reducedMotion) private var reduce
  @ScaledMetric(relativeTo: .subheadline) private var minimumWidth = 94.0
  @Namespace private var outline

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text(title).accessibilityAddTraits(.isHeader)
      LazyVGrid(columns: [GridItem(.adaptive(minimum: minimumWidth), spacing: 8)], alignment: .leading, spacing: 8) {
        ForEach(swatches) { swatch in
          Button {
            withAnimation(reduce ? nil : .spring(response: 0.34, dampingFraction: 0.8)) {
              selection = swatch.value
            }
          } label: {
            VStack(spacing: 5) {
              ZStack {
                Circle().fill(swatch.color).overlay { Circle().strokeBorder(.primary.opacity(0.35)) }
                  .frame(width: 26, height: 26)
                if selection == swatch.value {
                  Circle().strokeBorder(.primary, lineWidth: 2)
                    .frame(width: 34, height: 34)
                    .matchedGeometryEffect(id: "selection", in: outline)
                }
              }
              .frame(height: 34)
              Text(swatch.name).font(.subheadline).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, minHeight: 55)
            .padding(.vertical, 3)
            .contentShape(.rect)
          }
          .buttonStyle(.plain)
          .accessibilityLabel(swatch.name)
          .accessibilityAddTraits(selection == swatch.value ? .isSelected : [])
        }
      }
    }
    .padding(.vertical, 4)
  }
}

private struct SettingsPageStyle: ViewModifier {
  @Environment(\.canvasColor) private var canvas
  let title: String
  func body(content: Content) -> some View {
    content.scrollContentBackground(.hidden).background(canvas).navigationTitle(title)
  }
}

extension View {
  func settingsPage(_ title: String) -> some View { modifier(SettingsPageStyle(title: title)) }
}

struct SettingsStatus: View {
  var message: String
  var isError = false

  var body: some View {
    Text(message)
      .font(.footnote)
      .foregroundStyle(isError ? Color.red : Color.secondary)
      .accessibilityAddTraits(.updatesFrequently)
  }
}
