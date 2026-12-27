import AIOBooksKit
import SwiftUI

enum SettingsTopic: String, CaseIterable, Hashable {
  case appearance, home, reading, listening, goals, sync, downloads, data, about

  var title: String {
    switch self {
    case .appearance: "Appearance"
    case .home: "Overview and Discovery"
    case .reading: "Reading"
    case .listening: "Listening"
    case .goals: "Goals and saved"
    case .sync: "Sync and tracking"
    case .downloads: "Downloads"
    case .data: "Storage and backup"
    case .about: "About"
    }
  }
  var hint: String {
    switch self {
    case .appearance: "Background, colour and covers"
    case .home: "Start page, sections and catalog"
    case .reading: "Page turn, text and screen"
    case .listening: "Speed, skipping and sleep timer"
    case .goals: "Daily and yearly goal, authors"
    case .sync: "Other servers, AniList, Hardcover"
    case .downloads: "Offline storage, language and Wi-Fi"
    case .data: "Storage, backup, history and reset"
    case .about: "Version and updates"
    }
  }
  var icon: String {
    switch self {
    case .appearance: "paintpalette.fill"
    case .home: "house.fill"
    case .reading: "book.fill"
    case .listening: "headphones"
    case .goals: "target"
    case .sync: "arrow.triangle.2.circlepath"
    case .downloads: "arrow.down.circle.fill"
    case .data: "externaldrive.fill"
    case .about: "info.circle.fill"
    }
  }
  var color: Color {
    switch self {
    case .appearance: .purple
    case .home: .orange
    case .reading: .brown
    case .listening: .pink
    case .goals: .red
    case .sync: .green
    case .downloads: .blue
    case .data: .gray
    case .about: .indigo
    }
  }
}

/// The list of topics. Each one opens its own page.
struct SettingsView: View {
  @Environment(AppModel.self) private var model
  private static let groups: [[SettingsTopic]] = [
    [.appearance, .home], [.reading, .listening, .goals], [.sync, .downloads, .data], [.about],
  ]

  var body: some View {
    Form {
      if model.host {
        Section {
          NavigationLink(value: Route.admin) {
            Label("Admin", systemImage: "slider.horizontal.3")
          }
        }
      }
      Section {
        NavigationLink(value: Route.profiles) {
          Label {
            VStack(alignment: .leading, spacing: 2) {
              Text(model.username).font(.headline)
              Text("Account settings").font(.footnote).foregroundStyle(.secondary)
            }
          } icon: { ProfileBadge(name: model.username, size: 36) }
            .padding(.vertical, 4)
        }
      }
      ForEach(Self.groups, id: \.self) { topics in
        Section {
          ForEach(topics, id: \.self) { topic in
            NavigationLink(value: Route.settingsTopic(topic)) {
              Label {
                VStack(alignment: .leading, spacing: 2) {
                  Text(topic.title)
                  Text(topic.hint).font(.footnote).foregroundStyle(.secondary)
                }
              } icon: {
                Image(systemName: topic.icon).font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                  .frame(width: 30, height: 30).background(topic.color.gradient, in: .rect(cornerRadius: 8))
              }.padding(.vertical, 3)
            }
          }
        }
      }
    }
    .settingsPage("Settings")
  }
}

struct SettingsTopicView: View {
  let topic: SettingsTopic
  @State private var clearCache = false
  @State private var resetSettings = false
  @State private var coverBytes: Int64 = 0
  @State private var downloadBytes: Int64 = 0
  @Environment(AppModel.self) private var model
  @Environment(Theme.self) private var theme
  var body: some View {
    Form {
      switch topic {
      case .appearance: appearance
      case .home: home
      case .reading: reading
      case .listening: listening
      case .goals: goals
      case .sync: sync
      case .downloads: downloads
      case .data: data
      case .about: UpdateSection()
      }
    }
    .settingsPage(topic.title)
    .navigationBarTitleDisplayMode(.inline)
    .task {
      guard topic == .data else { return }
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
          theme.languageFallback = ""
          model.goal = ActivityHistory.defaultGoalMinutes
        }
      }
    }
  }

  @ViewBuilder private var appearance: some View {
    @Bindable var theme = theme
    Section("Background") {
      SettingsSwatches(
        title: "Theme",
        swatches: ["graphite", "black", "midnight", "forest", "plum"].map {
          SettingsSwatch(value: $0, name: $0.capitalized, color: Color(rgb: Theme.backgrounds[$0] ?? ""), dark: true)
        },
        selection: $theme.prefs.theme
      )
    }
    Section("Accent colour") {
      SettingsSwatches(
        title: "Colour",
        swatches: ["Automatic", "Peach", "Gold", "Mint", "Blue", "Lilac", "Rose", "Coral", "Lime"].map {
          let code = Theme.accents[$0] ?? ""
          return SettingsSwatch(value: code, name: $0,
                                color: Color(rgb: code))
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
      if theme.prefs.accent.isEmpty {
        Text("Automatic follows the cover in front on Overview, and the title you opened last elsewhere.")
          .font(.footnote).foregroundStyle(.secondary)
      }
    }
    Section("Moving background") {
      picker("Style", $theme.prefs.backdrop, BackdropStyle.allCases.map { ($0.rawValue, $0.title) },
             hint: "Stars and bubbles follow the tilt of your device")
      picker("Where", $theme.prefs.backdropWhere, [("overview", "Overview"), ("everywhere", "Every page")])
    }
    Section("Player") {
      picker("Player design", $theme.prefs.player, PlayerDesign.allCases.map { ($0.rawValue, $0.title) })
    }
    Section("Display") {
      Picker("Animations", selection: $theme.prefs.motion) {
        Text("Full").tag("full")
        Text("Reduced").tag("reduced")
      }.id("animations" + theme.prefs.accent)  // An open menu row keeps its old tint otherwise.
      picker("Cover size", $theme.prefs.covers, Self.sizes).id("covers" + theme.prefs.accent)
      Toggle("Short titles", isOn: $theme.prefs.shortTitles)
      Toggle("Haptics", isOn: $theme.prefs.haptics)
    }
  }

  @ViewBuilder private var home: some View {
    @Bindable var theme = theme
    Section("Start") {
      Picker("Start page", selection: $theme.prefs.start) {
        ForEach(AppTab.allCases.filter { $0 != .search }, id: \.self) { Text($0.rawValue).tag($0.rawValue) }
      }
    }
    Section("Shown on Overview") {
      Button("Edit overview sections") {
        model.router.tab = .overview
        model.router.paths[.overview] = []
        model.router.editOverviewRequested = true
      }
    }
    Section("Discovery") {
      picker("Start category", $theme.prefs.discoveryKind, CatalogKinds.all.map {
        ($0.rawValue, CatalogKinds.singular($0))
      })
      picker("Language", $theme.prefs.discoveryLanguage, DiscoveryLanguageMenu.options)
      Toggle("Hide titles in my library", isOn: $theme.prefs.hideOwned)
    }
  }

  @ViewBuilder private var reading: some View {
    @Bindable var theme = theme
    Section("Reader") {
      picker("Page turn", $theme.prefs.turn, [("flip", "Curl"), ("fade", "Fade"), ("none", "Instant")],
             hint: "For titles you have not set yourself")
      picker("Around the page", $theme.prefs.readerSurround, [("dark", "Dark"), ("paper", "Page colour")])
      Toggle("Keep screen on while reading", isOn: $theme.prefs.awake)
      picker("Default text size", $theme.prefs.textSize, Self.sizes)
    }
  }

  @ViewBuilder private var listening: some View {
    @Bindable var theme = theme
    Section("Playback") {
      Toggle("Skip silence (offline only)", isOn: $theme.prefs.skipSilence)
      picker("Skip buttons", $theme.prefs.skip, ["10", "15", "30", "45"].map { ($0, $0 + " sec") })
      picker("Playback speed", $theme.prefs.speed, ["0.8", "1", "1.15", "1.25", "1.5", "1.75", "2"].map { ($0, $0 + "×") })
      picker("Rewind after a pause", $theme.prefs.rewind, [("0", "Off"), ("5", "5 sec"), ("10", "10 sec"), ("30", "30 sec")],
             hint: "When you resume after 30 seconds or more")
      Toggle("Look up chapters online", isOn: $theme.prefs.onlineChapters)
    }
    Section("Night") {
      picker("Default sleep timer", $theme.prefs.sleep,
             [("0", "Off")] + ["15", "30", "45", "60"].map { ($0, $0 + " min") },
             hint: "Starts by itself from 10 PM to 5 AM")
    }
  }

  @ViewBuilder private var goals: some View {
    @Bindable var theme = theme
    @Bindable var model = model
    Section("Goals") {
      Picker("Daily goal", selection: $model.goal) {
        ForEach(ActivityHistory.goalMinutes, id: \.self) { Text("\($0) min").tag($0) }
      }
      YearGoalButton { goal in
        LabeledContent("Yearly goal", value: goal == 0 ? "Off" : "\(goal) " + (goal == 1 ? "book" : "books"))
          .foregroundStyle(Color.primary)
      }
    }
    Section("Saved") { SavedSettingsRows() }
    Section("Notifications") {
      Toggle("New books from followed authors", isOn: $theme.prefs.notifyAuthors)
    }
  }

  @ViewBuilder private var sync: some View {
    Section {
      NavigationLink(value: Route.sync) { Label("Sync", systemImage: "arrow.triangle.2.circlepath") }
      NavigationLink(value: Route.trackers) { Label("Tracking", systemImage: "books.vertical") }
    } footer: {
      Text("Progress, bookmarks and statistics of this profile sync by themselves with your server.")
    }
  }

  @ViewBuilder private var downloads: some View {
    @Bindable var theme = theme
    Section("Sources") {
      NavigationLink(value: Route.downloads) { Label("Downloads manager", systemImage: "internaldrive") }
      Text("Sources are managed in the web version").font(.footnote).foregroundStyle(.secondary)
      Picker("Source language", selection: $theme.language) {
        ForEach(Self.languages, id: \.0) { Text($0.1).tag($0.0) }
      }
      Picker("Fallback language", selection: $theme.languageFallback) {
        ForEach(Self.languages, id: \.0) { Text($0.1).tag($0.0) }
      }
      Toggle("Choose a source every time", isOn: Binding(
        get: { !theme.prefs.autoPickSource },
        set: { theme.prefs.autoPickSource = !$0 }
      ))
    }
    Section("Downloads") { Toggle("Wi-Fi only downloads", isOn: $theme.prefs.wifiOnly) }
  }

  @ViewBuilder private var data: some View {
    Section("Storage") {
      LabeledContent("Downloads", value: ByteCountFormatter.string(fromByteCount: downloadBytes, countStyle: .file))
      LabeledContent("Cached covers", value: ByteCountFormatter.string(fromByteCount: coverBytes, countStyle: .file))
      Button("Clear cover cache") { clearCache = true }
    }
    Section("Backup and history") {
      NavigationLink(value: Route.backup) { Label("Backup and history", systemImage: "archivebox") }
    }
    Section("Reset") {
      Button("Reset settings to defaults", role: .destructive) { resetSettings = true }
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
  /// The background themes are dark, so their check mark is white.
  var dark = false
  /// "Automatic" has no color of its own.
  var automatic: Bool { value.isEmpty }
  var id: String { value }
}

private struct SettingsSwatches: View {
  let title: String
  let swatches: [SettingsSwatch]
  @Binding var selection: String
  @Environment(\.reducedMotion) private var reduce
  @ScaledMetric(relativeTo: .subheadline) private var minimumWidth = 64.0
  private static let rainbow: [Color] = [.red, .orange, .yellow, .green, .teal, .blue, .purple, .pink, .red]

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
            VStack(spacing: 6) {
              Circle()
                .fill(swatch.automatic
                  ? AnyShapeStyle(AngularGradient(colors: Self.rainbow, center: .center))
                  : AnyShapeStyle(swatch.color))
                .overlay { Circle().strokeBorder(.white.opacity(0.25)) }
                .frame(width: 44, height: 44)
                .overlay {
                  if selection == swatch.value {
                    Image(systemName: "checkmark").font(.headline.bold())
                      .foregroundStyle(swatch.dark ? .white : .black)
                  }
                }
                .padding(4)
                .overlay {
                  if selection == swatch.value { Circle().strokeBorder(.primary, lineWidth: 2) }
                }
              Text(swatch.name).font(.caption.weight(selection == swatch.value ? .semibold : .regular))
                .lineLimit(1).minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 2)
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
    content.readableContent().scrollContentBackground(.hidden).background(canvas).navigationTitle(title)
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
