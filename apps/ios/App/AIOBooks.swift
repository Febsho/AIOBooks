import AIOBooksKit
import CoreSpotlight
import SwiftUI

@main struct AIOBooksApp: App {
  @UIApplicationDelegateAdaptor(DownloadDelegate.self) private var downloadDelegate
  @State private var session = Session()
  @State private var theme = Theme()
  var body: some Scene {
    let _ = WidgetPlaybackRequest.shared.session = session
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
  @State private var pendingSpotlight: String?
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
    let accent = theme.accent(session.model?.category ?? .audio)
    let artwork = session.model?.pageArtwork
    ZStack {
      canvas.ignoresSafeArea()
      if let model = session.model {
        GeometryReader { viewport in
          Shell(router: model.router).environment(model)
            .environment(\.adaptiveLayout, AdaptiveLayout(size: viewport.size))
            .modifier(ClubScope(model: model, incoming: $incomingClub)).id(model.accountID)
        }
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
    .tint(accent)
    .environment(\.accent, accent)
    .animation(calm ? nil : .spring(duration: 0.45), value: theme.artworkAccent?.color)
    .task(id: [session.model?.accountID, artwork]) {
      guard let model = session.model, let path = artwork, !path.isEmpty else {
        theme.artworkAccent = nil
        return
      }
      let image = try? await CatalogArtwork.image(path, alternate: "", client: model.client, covers: model.covers, limit: 280)
      let colors = if let image { await model.covers.palette(image: image) } else { [CatalogCoverColor]() }
      if !Task.isCancelled {
        theme.artworkAccent = colors.first?.readableOnDark
      }
    }
    .animation(calm ? nil : .smooth, value: session.model?.accountID)
    .onOpenURL { url in
      if url.isFileURL, url.pathExtension.lowercased() == "aioclub" {
        incomingClub = url
        return
      }
      if url.scheme == "aiobooks", url.host == "library" {
        session.model?.router.showLibrary()
        return
      }
      guard url.scheme == "aiobooks", url.host == "continue",
        url.lastPathComponent.count == 32, url.lastPathComponent.allSatisfy(\.isHexDigit)
      else { return }
      pendingBook = url.lastPathComponent
      continueBook()
    }
    .onContinueUserActivity(CSSearchableItemActionType) { activity in
      guard let token = activity.userInfo?[CSSearchableItemActivityIdentifier] as? String else { return }
      if let model = session.model { model.requestSpotlight(token) }
      else if session.restoring { pendingSpotlight = token }
    }
    .onChange(of: session.model?.accountID) {
      if let model = session.model, let pendingSpotlight {
        model.requestSpotlight(pendingSpotlight)
        self.pendingSpotlight = nil
      }
      continueBook()
      openShortcut()
    }
    .onChange(of: session.restoring) { if !session.restoring && session.model == nil { pendingSpotlight = nil } }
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
        if model.offline && !model.needsSignIn { await model.refreshLibrary() }
        await model.settings.sync(model)
        if !model.offline, let account = try? await model.client.validateSession() {
          session.updateUsername(account.username, for: model)
        }
        await model.saved.load(model)
        await model.saved.authorNews(model)
        if model.saved.state?.authors.isEmpty == false { await SavedLibrary.scheduleRefresh() }
      }
    }
    .alert("Sign in again", isPresented: Bindable(session).showingReauthentication) {
      SecureField("Password", text: Bindable(session).password)
      Button("Sign in") { Task { await session.reauthenticate() } }
      Button("Cancel", role: .cancel) { session.password = "" }
    } message: { Text(session.reauthenticationError ?? session.model?.username ?? "") }
    .onChange(of: session.reauthenticationError) { _, error in
      if error != nil { session.showingReauthentication = true }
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
  @Environment(\.adaptiveLayout) private var layout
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
        stack(.search) { SearchView() }
      }
    }
    .tabViewStyle(.sidebarAdaptable)
    .defaultAdaptableTabBarPlacement(layout.showsSidebar ? .sidebar : .automatic)
    .tabBarMinimizeBehavior(.onScrollDown)
    .miniPlayer(enabled: model.playback.accessory != nil)
    .environment(\.effectsPaused, router.media != nil || model.failure != nil)
    .sheet(item: presentation(audio: true), onDismiss: openPendingMedia) { media in
      AudioPlayerView(item: media.item, initialBookmark: media.bookmark)
        .presentationSizing(AdaptiveSheetSizing(wide: layout.isWide))
        .presentationDragIndicator(.visible)
        .presentationBackground(.clear)
    }
    .fullScreenCover(item: presentation(audio: false), onDismiss: openPendingMedia) { media in
      ReaderView(item: media.item, bookmark: media.bookmark).modifier(BookOpening(item: media.item)).bookZoom(media.source, in: zoom, reduce: reduce)
    }
    .environment(\.coverNamespace, zoom)
    .modifier(Celebrations())
    .modifier(DownloadStatus())
    .safeAreaInset(edge: .top, spacing: 0) {
      if model.needsSignIn && session.connected {
        Button("Sign in again", systemImage: "person.crop.circle.badge.exclamationmark") {
          session.reauthenticationError = nil
          session.showingReauthentication = true
        }.font(.caption).buttonStyle(.glass)
      }
    }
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
    model.removeFinishedDownloadsIfIdle()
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
        .tracksViewport()
        .topFade()
        .pauseEffects(!(router.paths[tab] ?? []).isEmpty)
        .navigationTitle(tab == .overview ? "" : tab.rawValue)
        .toolbar {
          if tab == .library {
            ToolbarItem(placement: .topBarTrailing) {
              Button("Activity", systemImage: "arrow.down.circle") { router.push(.activity) }
            }
          }
          ToolbarItem(placement: .topBarTrailing) {
            Menu {
              Section(model.username) {
                Button("Account settings", systemImage: "person") { router.push(.profiles) }
              }
              Button("Settings", systemImage: "gearshape") { router.push(.settings) }
              Button(
                "Sign out", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive
              ) { model.signOut() }
            } label: {
              if let icon = model.avatarIcon(30) {
                Image(uiImage: icon).accessibilityLabel("Account")
              } else {
                Label("Account", systemImage: "person.crop.circle")
              }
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
            case .author(let page): AuthorView(page: page)
            case .owned(let id): OwnedDetail(id: id)
            case .mangaSeries(let id): MangaSeriesView(id: id)
            case .titles(let list): TitleListView(list: list)
            case .search(let title):
              SearchView(initialTitle: title).navigationTitle("Search").navigationBarTitleDisplayMode(.inline)
            case .collections: CollectionsView()
            case .finished: FinishedTitlesView()
            case .collection(let id): CollectionView(id: id)
            case .downloads: DownloadsManager()
            case .sync: SyncView()
            case .trackers: TrackersView()
            case .backup: BackupView()
            case .profiles: ProfilesView()
            case .serverUsers: ServerUsersView()
            case .editor(let id): MetadataEditorView(itemID: id)
            case .detail(let selection):
              DetailView(book: selection.book, chapter: selection.chapter).bookZoom(selection.source, in: zoom, reduce: reduce)
            }
          }.tracksViewport().topFade().pauseEffects(router.paths[tab]?.last != route)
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
