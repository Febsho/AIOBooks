import AIOBooksKit
import SwiftUI

@main struct AIOBooksTVApp: App {
  @State private var store = TVStore()
  @State private var playback = TVPlayback()

  var body: some Scene {
    WindowGroup {
      TVRootView()
        .environment(store)
        .environment(playback)
        .preferredColorScheme(.dark)
    }
  }
}

extension EnvironmentValues {
  @Entry var reducedMotion: Bool = false
}

/// What opens on top of the tabs.
enum TVScreen: Identifiable {
  case player(LibraryItem)
  case reader(LibraryItem)

  var id: String {
    switch self {
    case .player(let item): "player." + item.id
    case .reader(let item): "reader." + item.id
    }
  }
}

struct TVRootView: View {
  @Environment(TVStore.self) private var store
  @Environment(TVPlayback.self) private var playback
  @Environment(\.accessibilityReduceMotion) private var reduce

  var body: some View {
    @Bindable var store = store
    Group {
      if store.client == nil {
        if store.restoring { ProgressView("AIOBooks") } else { TVSignInView() }
      } else {
        TabView {
          Tab("Home", systemImage: "house") { NavigationStack { TVHomeView() } }
          Tab("Discover", systemImage: "sparkles.tv") { NavigationStack { TVDiscoveryView() } }
          Tab("Library", systemImage: "books.vertical") { NavigationStack { TVLibraryView() } }
          Tab("Search", systemImage: "magnifyingglass", role: .search) { NavigationStack { TVSearchView() } }
          Tab("Settings", systemImage: "gearshape") { NavigationStack { TVSettingsView() } }
        }
        .fullScreenCover(item: $store.screen) { screen in
          switch screen {
          case .player(let item): TVPlayerView(item: item)
          case .reader(let item): TVReaderView(item: item)
          }
        }
      }
    }
    .environment(\.reducedMotion, reduce)
    .task { await store.restore() }
    .onPlayPauseCommand { playback.toggle() }
    .alert("AIOBooks", isPresented: Binding(get: { store.message != nil }, set: { if !$0 { store.message = nil } })) {
      Button("OK", role: .cancel) {}
    } message: {
      Text(store.message ?? "")
    }
  }
}

/// SwiftUI has a type of the same name.
typealias LibraryItem = AIOBooksKit.LibraryItem
