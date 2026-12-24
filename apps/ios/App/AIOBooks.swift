import AIOBooksKit
import SwiftUI

@main struct AIOBooksApp: App {
  @UIApplicationDelegateAdaptor(DownloadDelegate.self) private var downloadDelegate
  @State private var session = Session()
  @State private var theme = Theme()
  var body: some Scene {
    WindowGroup { RootView().environment(session).environment(theme) }
      .backgroundTask(.appRefresh(SavedLibrary.refreshID)) {
        await session.restore()
        while await session.restoring {
          do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
        }
        guard let model = await session.model else { return }
        await model.saved.load(model)
        await SavedLibrary.scheduleRefresh()
        await model.saved.authorNews(model)
      }
  }
}

struct RootView: View {
  @State private var incomingClub: URL?
  @State private var pendingBook: String?
  @Environment(\.scenePhase) private var phase

  private func openShortcut() {
    guard let model = session.model, let action = BookShortcutRequest.shared.action else { return }
    BookShortcutRequest.shared.action = nil
    switch action {
    case .continueListening: model.requestContinueListening()
    case .random:
      model.router.media = nil
      model.router.paths[.discovery] = []
      model.router.tab = .discovery
      model.router.randomRequested = true
    }
  }

  private func continueBook() {
    guard let model = session.model, let pendingBook else { return }
    self.pendingBook = nil
    model.requestTitle(pendingBook)
  }

  @Environment(Session.self) private var session
  @Environment(Theme.self) private var theme
  @Environment(\.colorScheme) private var scheme
  @Environment(\.accessibilityReduceMotion) private var reduce
  var body: some View {
    let calm = reduce || theme.prefs.motion == "reduced"
    let canvas = theme.background(.dark)
    ZStack {
      canvas.ignoresSafeArea()
      if let model = session.model {
        Shell(router: model.router).environment(model)
          .modifier(ClubScope(model: model, incoming: $incomingClub)).id(model.accountID)
      } else if session.restoring {
        ProgressView("AIOBooks")
      } else {
        SignInView()
      }
    }
    // The web app only has dark backgrounds, so the app is dark regardless of the system setting.
    .preferredColorScheme(.dark)
    .environment(\.canvasColor, canvas)
    .environment(\.reducedMotion, calm)
    .tint(theme.accent(session.model?.category ?? .audio))
    .environment(\.accent, theme.accent(session.model?.category ?? .audio))
    .animation(calm ? nil : .smooth, value: session.model?.accountID)
    .onOpenURL { url in
      if url.isFileURL, url.pathExtension.lowercased() == "aioclub" {
        incomingClub = url
        return
      }
      guard url.scheme == "aiobooks", url.host == "continue",
        url.lastPathComponent.count == 32, url.lastPathComponent.allSatisfy(\.isHexDigit)
      else { return }
      pendingBook = url.lastPathComponent
      continueBook()
    }
    .onChange(of: session.model?.accountID) {
      continueBook()
      openShortcut()
    }
    .onChange(of: BookShortcutRequest.shared.action, initial: true) { openShortcut() }
    .task(id: session.model?.accountID) {
      guard let model = session.model else { return }
      await model.saved.load(model)
      await model.saved.authorNews(model)
      if model.saved.state?.authors.isEmpty == false { await SavedLibrary.scheduleRefresh() }
    }
    .onChange(of: phase) {
      guard let model = session.model else { return }
      Task { await model.account.sync(model) }
      guard phase == .active else { return }
      Task {
        await model.saved.load(model)
        await model.saved.authorNews(model)
        if model.saved.state?.authors.isEmpty == false { await SavedLibrary.scheduleRefresh() }
      }
    }
    .task { await session.restore() }
    .modifier(UpdateOffer())
  }
}

struct Shell: View {
  @Bindable var router: Router
  @Environment(AppModel.self) private var model
  @Environment(Session.self) private var session
  @Namespace private var zoom
  @Environment(\.reducedMotion) private var reduce
  var body: some View {
    @Bindable var model = model
    TabView(selection: $router.tab) {
      Tab("Overview", systemImage: "house", value: AppTab.overview) {
        stack(.overview) { OverviewView() }
      }
      Tab("My Library", systemImage: "books.vertical", value: AppTab.library) {
        stack(.library) { LibraryView(kind: router.libraryKind) }
      }
      Tab("Discovery", systemImage: "sparkles", value: AppTab.discovery) {
        stack(.discovery) { DiscoveryView() }
      }
      Tab("Statistics", systemImage: "chart.bar", value: AppTab.statistics) {
        stack(.statistics) { StatisticsView() }
      }
      Tab("Search", systemImage: "magnifyingglass", value: AppTab.search, role: .search) {
        stack(.search) { SearchView(initialTitle: router.searchTitle) }
      }
    }
    .tabViewStyle(.sidebarAdaptable)
    .tabBarMinimizeBehavior(.onScrollDown)
    .miniPlayer(enabled: model.playback.accessory != nil)
    .environment(\.effectsPaused, router.media != nil || model.failure != nil)
    .sheet(item: presentation(audio: true), onDismiss: openPendingMedia) { media in
      AudioPlayerView(item: media.item)
        .presentationDragIndicator(.visible)
        .presentationBackground(.clear)
    }
    .fullScreenCover(item: presentation(audio: false), onDismiss: openPendingMedia) { media in
      ReaderView(item: media.item).bookZoom(media.source, in: zoom, reduce: reduce)
    }
    .environment(\.coverNamespace, zoom)
    .overlay(alignment: .top) {
      if let toast = model.toast {
        Text(toast).font(.bookCaption).padding().glassEffect().padding()
          .task(id: toast) {
            AccessibilityNotification.Announcement(toast).post()
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { model.toast = nil }
          }
      }
    }
    .alert(
      "Something went wrong",
      isPresented: Binding(get: { model.failure != nil }, set: { if !$0 { model.failure = nil } })
    ) {
      Button("OK") {}
    } message: {
      Text(model.failure ?? "")
    }
  }
  private func openPendingMedia() {
    model.openRequestedTitle()
    model.continueListeningIfReady()
  }

  private func presentation(audio: Bool) -> Binding<MediaPresentation?> {
    Binding {
      guard let media = router.media, (media.item.kind == .audio) == audio else { return nil }
      return media
    } set: { value in
      if let media = router.media, (media.item.kind == .audio) == audio { router.media = value }
    }
  }

  func stack<V: View>(_ tab: AppTab, @ViewBuilder content: () -> V) -> some View {
    NavigationStack(
      path: Binding(get: { router.paths[tab] ?? [] }, set: { router.paths[tab] = $0 })
    ) {
      content()
        .topFade()
        .pauseEffects(!(router.paths[tab] ?? []).isEmpty)
        .navigationTitle(tab == .overview ? "" : tab.rawValue)
        .toolbar {
          ToolbarItem(placement: .topBarTrailing) {
            Button("Activity", systemImage: "arrow.down.circle") { router.push(.activity) }
          }
          ToolbarItem(placement: .topBarTrailing) {
            Menu {
              Section(model.username) {
                ForEach(session.profiles.filter { $0 != session.current }) { profile in
                  Button("Switch to \(profile.username)", systemImage: "person") {
                    Task { await session.switchTo(profile) }
                  }
                }
                Button("Profiles", systemImage: "person.2") { router.push(.profiles) }
              }
              Button("Settings", systemImage: "gearshape") { router.push(.settings) }
              Button("Connections", systemImage: "network") { router.push(.connections) }
              Button(
                "Sign out", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive
              ) { model.signOut() }
            } label: {
              Label("Account", systemImage: "person.crop.circle")
            }
          }
        }
        .navigationDestination(for: Route.self) { route in
          Group {
            switch route {
            case .history: HistoryView()
            case .activity: ActivityView()
            case .settings: SettingsView()
            case .settingsTopic(let topic): SettingsTopicView(topic: topic)
            case .connections: ConnectionsView()
            case .sync: SyncView()
            case .trackers: TrackersView()
            case .backup: BackupView()
            case .profiles: ProfilesView()
            case .editor(let id): MetadataEditorView(itemID: id)
            case .detail(let selection):
              DetailView(book: selection.book).bookZoom(selection.source, in: zoom, reduce: reduce)
            }
          }.topFade().pauseEffects(router.paths[tab]?.last != route)
        }
    }
    .pauseEffects(router.tab != tab)
  }
}

extension View {
  @ViewBuilder func miniPlayer(enabled: Bool) -> some View {
    if #available(iOS 26.1, *) {
      tabViewBottomAccessory(isEnabled: enabled) { MiniPlayerView() }
    } else {
      tabViewBottomAccessory { if enabled { MiniPlayerView() } }
    }
  }

  @ViewBuilder func bookZoom(_ id: String?, in namespace: Namespace.ID, reduce: Bool) -> some View {
    if let id, !reduce { navigationTransition(.zoom(sourceID: id, in: namespace)) } else { self }
  }
}
