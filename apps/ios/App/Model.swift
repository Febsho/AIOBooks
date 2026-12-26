import AIOBooksKit
import CryptoKit
import Network
import SwiftUI

enum AppTab: String, CaseIterable {
  case overview = "Overview"
  case library = "My Library"
  case discovery = "Discovery"
  case statistics = "Statistics"
  case search = "Search"
}

struct LibraryStreamPick: Identifiable {
  let id = UUID()
  let item: LibraryItem
  var bookmark: Bookmark? = nil
  var source: String? = nil
}

enum Route: Hashable {
  case history, activity, settings, sync, trackers, backup, profiles, serverUsers, admin
  case settingsTopic(SettingsTopic)
  case detail(Selection)
  case editor(String), author(AuthorPage), finished, collection(UUID), collections, downloads
  /// A title of the library, by its id.
  case owned(String), mangaSeries(String)
  case titles(TitleList)
  /// The catalog search for a title.
  case search(String)
  struct Selection: Hashable {
    let id = UUID()
    let book: Book
    let source: String?
    /// A manga chapter the page starts with, as when a missing one is fetched.
    var chapter = ""
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
  }
}

/// An author together with the kind of the title the page was opened from.
struct AuthorPage: Hashable {
  let name: String
  var kind: BookKind? = nil
  var seed: Book? = nil
  static func == (lhs: Self, rhs: Self) -> Bool { lhs.name == rhs.name && lhs.kind == rhs.kind }
  func hash(into hasher: inout Hasher) { hasher.combine(name); hasher.combine(kind) }
}

struct MediaPresentation: Identifiable {
  let id = UUID()
  let item: LibraryItem
  let source: String?
  var bookmark: Bookmark? = nil
}

@MainActor @Observable final class Router {
  var tab: AppTab
  var paths: [AppTab: [Route]] = [:]
  var libraryKind: BookKind?
  var libraryVisit = UUID()
  var randomRequested = false
  var editOverviewRequested = false

  func showLibrary(_ kind: BookKind? = nil) {
    libraryKind = kind
    libraryVisit = UUID()
    paths[.library] = []
    tab = .library
  }

  var media: MediaPresentation?
  var streamPick: LibraryStreamPick?
  init(tab: AppTab) { self.tab = tab }
  func push(_ route: Route) { paths[tab, default: []].append(route) }
  /// Opens on top of the page in front, so that going back returns to it.
  func search(_ title: String) { push(.search(title)) }
  func detail(_ book: Book, source: String? = nil, chapter: String = "") {
    push(.detail(.init(book: book, source: source, chapter: chapter)))
  }
}

func errorMessage(_ error: Error) -> String {
  switch error {
  case ClientError.invalidServerURL: "Enter an HTTPS server address or use HTTP on localhost."
  case ClientError.unauthorized(let message): message ?? "Please sign in again."
  case ClientError.http(let code, let message): message ?? "Server returned HTTP \(code)."
  case ClientError.exists(let message): message ?? "This title is already in your library."
  default: error.localizedDescription
  }
}

@MainActor @Observable final class AppModel {
  let client: AIOBooksClient
  var username: String
  /// The own profile picture, also kept for offline starts.
  var avatar: UIImage?
  let profileKey: String
  let router: Router
  let progress: ProgressSync
  let accountID: String
  let covers: CoverCache
  var downloads: OfflineLibrary
  var offline = false
  var fractions: [String: Double] = [:]
  var finishedDownloads = 0
  var downloadErrors: [String: String] = [:]
  var pausedDownloads: Set<String> {
    didSet { UserDefaults.standard.set(Array(pausedDownloads), forKey: "aio.pausedDownloads." + accountID) }
  }
  var finishedDownloadsToRemove: Set<String> {
    didSet { UserDefaults.standard.set(Array(finishedDownloadsToRemove), forKey: "aio.finishedDownloads." + accountID) }
  }
  @ObservationIgnored var transfers: [String: Task<Void, Never>] = [:]
  private let widget = ContinueWriter()
  private var libraryReady = false
  private var pulledLibraryPositions = false
  private var requestedTitle: String?
  private var requestedCatalogBook: Book?
  private var continueListeningRequested = false
  let saved = SavedLibrary()
  let account: AccountSync
  let settings: ProfileSettings
  var needsSignIn = false
  var accentArtwork: String?
  /// The cover in front of the ring on Overview, which colors that page.
  var overviewArtwork: String?
  /// The cover that sets the automatic accent on the page in front.
  var pageArtwork: String? {
    let overview = router.tab == .overview && router.media == nil && router.paths[.overview]?.isEmpty != false
    return overview ? overviewArtwork ?? accentArtwork : accentArtwork
  }
  /// This device and the other devices of the profile together.
  var activity: ActivityHistory { history.adding(account.others) }
  let playback = PlaybackController()
  var host = false
  let catalog = CatalogController()
  let tracking = TrackingController()
  var positions: [String: Position] = [:]
  @ObservationIgnored private(set) var historySave: Task<Void, Never>?
  var history: ActivityHistory {
    didSet {
      guard active else { return }
      historySave = Task.detached(priority: .utility) { [historySave, history, accountID] in
        await historySave?.value
        if let data = try? JSONEncoder().encode(history) {
          UserDefaults.standard.set(data, forKey: "history." + accountID)
        }
      }
    }
  }
  var library: [LibraryItem] = [] {
    didSet { indexLibrary(); indexSpotlight() }
  }
  private(set) var libraryByID: [String: LibraryItem] = [:]
  private(set) var ownershipIndex: [String: [LibraryItem]] = [:]
  /// Every title once, with all its versions.
  private(set) var works: [LibraryWork] = []
  @ObservationIgnored private(set) var workIndex: [String: Int] = [:]
  private(set) var mangaSeries: [MangaSeries] = []
  private(set) var chapterFolders: [String: String] = [:]
  private var seriesSummaries: [MangaSeries] = []
  var coverVersions: [String: Int] = [:]
  private var spotlightRequest: String?
  @ObservationIgnored private var coverRefresh: Task<Void, Never>?

  func requestSpotlight(_ token: String) {
    if !openSpotlight(token) && !libraryReady { spotlightRequest = token }
  }

  private func indexLibrary() {
    libraryByID = Dictionary(library.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    mangaSeries = MangaSeries.folders(in: library, summaries: seriesSummaries)
    chapterFolders = Dictionary(mangaSeries.flatMap { folder in folder.chapters.map { ($0, folder.id) } },
                                uniquingKeysWith: { first, _ in first })
    if let token = spotlightRequest, openSpotlight(token) { spotlightRequest = nil }
    ownershipIndex = SavedLibrary.index(library)
    works = LibraryWork.group(library)
    workIndex = Dictionary(works.enumerated().flatMap { index, work in work.versions.map { ($0.id, index) } },
                           uniquingKeysWith: { first, _ in first })
  }
  var loadingLibrary = false
  var libraryError: String?
  var category: BookKind = .audio
  var toast: String?
  var failure: String?
  private(set) var active = true
  private var revision = 0
  private let endSession: () -> Void

  static func profileID(server: String, profileKey: String) -> String {
    SHA256.hash(data: Data((server + "\n" + profileKey).utf8))
      .map { String(format: "%02x", $0) }.joined()
  }

  init(client: AIOBooksClient, username: String, profileKey: String, tab: AppTab, endSession: @escaping () -> Void)
    throws
  {
    self.client = client
    self.username = username
    self.profileKey = profileKey
    self.router = Router(tab: tab)
    self.endSession = endSession
    let key = Self.profileID(server: client.server.url.absoluteString, profileKey: profileKey)
    accountID = key
    pausedDownloads = Set(UserDefaults.standard.stringArray(forKey: "aio.pausedDownloads." + key) ?? [])
    finishedDownloadsToRemove = Set(UserDefaults.standard.stringArray(forKey: "aio.finishedDownloads." + key) ?? [])
    history =
      UserDefaults.standard.data(forKey: "history." + key).flatMap {
        try? JSONDecoder().decode(ActivityHistory.self, from: $0)
      } ?? ActivityHistory()
    let file = URL.applicationSupportDirectory.appending(path: key + "/progress.json")
    try FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    let directory = file.deletingLastPathComponent()
    account = AccountSync(folder: directory, accountID: key)
    settings = ProfileSettings(folder: directory)
    saved.restore(key)
    let cache = try OfflineLibrary(account: directory)
    downloads = cache
    library = cache.items
    seriesSummaries = cache.series
    covers = CoverCache(directory: directory.appending(path: "offline/covers"),
                        paths: cache.items.map(\.cover) + cache.series.map(\.cover))
    progress = try ProgressSync(
      client: client, account: profileKey, store: FileProgressStore(url: file))
    indexLibrary()
    playback.attach(self)
  }

  func signOut() {
    guard active else { return }
    router.media = nil
    playback.stop()
    for title in downloads.titles.values where !title.complete {
      BackgroundDownloads.shared.cancel(title.identity)
    }
    transfers.values.forEach { $0.cancel() }
    active = false
    coverRefresh?.cancel()
    LibrarySpotlight.shared.replace(with: [])
    widget.clear()
    playback.reading = nil
    endSession()
  }
  @discardableResult func expired(_ error: Error) -> Bool {
    guard case ClientError.unauthorized = error else { return false }
    needsSignIn = true
    offline = true
    if active { LibrarySpotlight.shared.replace(with: []) }
    return true
  }
  func report(_ error: Error) {
    if !expired(error) && active && !Task.isCancelled { failure = errorMessage(error) }
  }
  func refreshLibrary() async {
    guard !needsSignIn else { return }
    revision += 1
    let request = revision
    loadingLibrary = true
    libraryError = nil
    Task { await loadAvatar() }
    defer {
      if active, request == revision {
        loadingLibrary = false
        libraryReady = true
        removeFinishedDownloadsIfIdle()
        if libraryError == nil && !offline { widget.update(self) }
        openRequestedTitle()
        continueListeningIfReady()
      }
    }
    do {
      let response = try await client.library()
      guard active, request == revision, !Task.isCancelled else { return }
      var ids = Set<String>()
      seriesSummaries = response.series
      library = (response.items + downloads.titles.values.filter(\.complete).map(\.item)).filter { ids.insert($0.id).inserted }
      offline = false
      let previous = downloads.titles
      do { try downloads.update(library, series: mangaSeries) } catch { report(error) }
      for (id, title) in previous where downloads.titles[id] == nil {
        BackgroundDownloads.shared.cancel(title.identity)
        downloadErrors[id] = nil
      }
      for id in transfers.keys where downloads.titles[id] == nil { cancelTransfer(id) }
      resumeDownloads()
      let paths = library.map(\.cover) + mangaSeries.map(\.cover)
      coverRefresh?.cancel()
      coverRefresh = Task {
        await syncChapterCovers()
        guard !Task.isCancelled, active else { return }
        let pendingPaths = Set(library.filter { downloads.pendingChapterCovers[$0.id] != nil }.map(\.cover))
        await covers.update(paths, client: client, keeping: pendingPaths) { [weak self] path in
          guard let self, self.active else { return }
          self.coverVersions[path, default: 0] += 1
        }
      }
      Task {
        await pullPositions()
        pulledLibraryPositions = true
        continueListeningIfReady()
      }
      if let book = playback.reading { playback.reading = library.first { $0.id == book.id } }
      if let audio = playback.current, !ids.contains(audio.id) {
        playback.stop(save: false)
        if router.media?.item.kind == .audio { router.media = nil }
      }
    } catch {
      if !expired(error), request == revision, !Task.isCancelled {
        if (error as? URLError)?.isConnectivityFailure == true { offline = true }
        else { libraryError = errorMessage(error) }
      }
    }
  }
  func reloadCover(_ path: String) async {
    guard !path.isEmpty else { return }
    coverRefresh?.cancel()
    await covers.invalidate(path)
    try? await covers.persist(path, client: client)
    if active { coverVersions[path, default: 0] += 1 }
  }

  func setChapterCover(_ item: LibraryItem, file: Int, page: Int?) async {
    do {
      guard active else { return }
      if offline, let page, let local = local(item.id),
         let data = try await local.page(file: file, page: page).inlineImage {
        guard active else { return }
        try downloads.queueChapterCover(.init(file: file, page: page), for: item.id)
        try await covers.store(data, for: item.cover)
        if active { coverVersions[item.cover, default: 0] += 1 }
      } else {
        _ = try await client.chapterCover(id: item.id, file: file, page: page)
        guard active else { return }
        if downloads.pendingChapterCovers[item.id] != nil { try downloads.queueChapterCover(nil, for: item.id) }
        await reloadCover(item.cover)
      }
      if active { toast = page == nil ? "Chapter cover reset." : "Chapter cover updated." }
    } catch { report(error) }
  }

  private func syncChapterCovers() async {
    for (id, choice) in downloads.pendingChapterCovers {
      guard active, !Task.isCancelled else { return }
      do {
        _ = try await client.chapterCover(id: id, file: choice.file, page: choice.page)
        guard active, !Task.isCancelled, downloads.pendingChapterCovers[id] == choice else { continue }
        try downloads.queueChapterCover(nil, for: id)
      } catch {
        if expired(error) { return }
      }
    }
  }

  func refreshPositions() async {
    positions = await progress.snapshot.positions
    LibraryPaper.migrateTextSize(account: accountID, library: library, positions: positions)
    if accentArtwork == nil {
      accentArtwork = titles.filter { positions[$0.id]?.reset != true && positions[$0.id] != nil }
        .max { (positions[$0.id]?.at ?? 0) < (positions[$1.id]?.at ?? 0) }?.cover
    }
    if libraryReady { widget.update(self) }
  }

  func requestContinueListening() {
    continueListeningRequested = true
    if router.media != nil { router.media = nil }
    else { continueListeningIfReady() }
  }

  func continueListeningIfReady() {
    guard active, continueListeningRequested, router.media == nil else { return }
    let current = playback.current.flatMap { item in
      playback.status != "Finished" ? item : nil
    }
    let item = current ?? titles.filter {
      guard $0.kind == .audio, let mark = positions[$0.id] else { return false }
      return mark.reset != true && !saved.isSetAside($0, at: mark) && (!offline || local($0.id) != nil)
    }.max { (positions[$0.id]?.at ?? 0) < (positions[$1.id]?.at ?? 0) }
    guard item != nil || (libraryReady && (pulledLibraryPositions || offline || libraryError != nil))
    else { return }
    continueListeningRequested = false
    if let item { open(item) }
    else { toast = "No audiobook to continue." }
  }

  func requestTitle(_ token: String) {
    requestedTitle = token
    openRequestedTitle()
  }

  func requestCatalogBook(_ book: Book) {
    requestedCatalogBook = book
    if router.media != nil { router.media = nil }
    else { openRequestedTitle() }
  }

  func openRequestedTitle() {
    guard active else { return }
    if let book = requestedCatalogBook, router.media == nil {
      requestedCatalogBook = nil
      router.detail(book)
      return
    }
    guard let token = requestedTitle else { return }
    if let item = library.first(where: { ContinueWriter.token(account: accountID, id: $0.id) == token }) {
      if let media = router.media {
        if media.item.id == item.id { requestedTitle = nil }
        else { router.media = nil }
        return
      }
      requestedTitle = nil
      open(item)
    } else if libraryReady {
      requestedTitle = nil
      toast = libraryError ?? (offline ? "This title isn’t downloaded." : "Title not found in My Library.")
    }
  }

  func startOffline() {
    libraryReady = true
    removeFinishedDownloadsIfIdle()
    resumeDownloads()
    widget.update(self)
  }

  func publishWidget() { widget.update(self) }

  func pullPositions() async {
    do { try await syncPositions() } catch { expired(error) }
  }

  func syncPositions(itemID: String? = nil, pull: Bool = true) async throws {
    guard active else { return }
    guard await client.username != nil else { return }
    for attempt in 0..<4 {
      try Task.checkCancellation()
      do {
        if pull { try await progress.synchronize(itemID: itemID) }
        else { try await progress.flush() }
        let previous = positions
        await refreshPositions()
        if itemID == nil, !playback.playing, let id = playback.current?.id,
          let mark = positions[id], mark.at > (previous[id]?.at ?? 0) {
          playback.adopt(mark)
        }
        return
      } catch ProgressError.syncInProgress where attempt < 3 {
        try await Task.sleep(for: .milliseconds(500))
      }
    }
  }
  func requestPlay(_ item: LibraryItem, source: String? = nil, bookmark: Bookmark? = nil, chooseSource: Bool = true) {
    if let folder = mangaSeries.first(where: { $0.id == item.id }) {
      router.push(.mangaSeries(folder.id))
      return
    }
    if chooseSource, !offline, local(item.id) == nil {
      router.streamPick = LibraryStreamPick(item: item, bookmark: bookmark, source: source)
      return
    }
    open(item, source: source, bookmark: bookmark)
  }
  func openStarted(_ item: LibraryItem) {
    if let pick = router.streamPick {
      open(item, source: pick.source, bookmark: pick.bookmark)
    } else {
      open(item)
    }
  }
  func open(_ item: LibraryItem, source: String? = nil, bookmark: Bookmark? = nil) {
    guard active, router.media == nil else { return }
    if offline && local(item.id) == nil {
      toast = "This title isn’t saved offline. Connect to stream it."
      return
    }
    category = item.kind
    accentArtwork = item.cover
    if item.kind == .audio { playback.start(item, bookmark: bookmark) } else { playback.pause(); playback.preferReading() }
    router.media = MediaPresentation(item: item, source: source, bookmark: bookmark)
  }
  func openLibrary(itemID: String? = nil, folder: String) async {
    router.showLibrary()
    await refreshLibrary()
    guard active, !Task.isCancelled, router.tab == .library, router.paths[.library]?.isEmpty != false else { return }
    if let item = itemID.flatMap({ libraryByID[$0] }) ?? library.first(where: { $0.folder == folder }) {
      openStarted(item)
    } else {
      await refreshLibrary()
      if let item = itemID.flatMap({ libraryByID[$0] }) ?? library.first(where: { $0.folder == folder }) {
        openStarted(item)
      } else {
        toast = libraryError ?? "Title not found in My Library."
      }
    }
  }
}

@MainActor @Observable final class Session {
  var server = UserDefaults.standard.string(forKey: "serverOrigin") ?? ""
  var model: AppModel?
  var restoring = true
  var busy = false
  var message: String?
  var showingReauthentication = false
  var password = ""
  var reauthenticationError: String?
  var connected = true
  @ObservationIgnored private let network = NWPathMonitor()
  init() {
    network.pathUpdateHandler = { [weak self] path in
      let connected = path.status == .satisfied
      Task { @MainActor in
        self?.connected = connected
        if !connected, let model = self?.model, model.active {
          model.offline = true
          model.publishWidget()
        }
        if connected, let model = self?.model, model.offline, !model.needsSignIn {
          await model.refreshLibrary()
          await model.settings.sync(model)
        }
      }
    }
    network.start(queue: DispatchQueue(label: "AIOBooks network"))
  }

  func reauthenticate() async {
    guard !busy, connected, let model, !password.isEmpty else { return }
    busy = true
    defer { busy = false; password = "" }
    do {
      _ = try await model.client.login(username: model.username, password: password, profileKey: model.profileKey)
      model.needsSignIn = false
      model.offline = false
      showingReauthentication = false
      await model.refreshLibrary()
      await model.settings.sync(model)
      await model.saved.load(model)
    } catch { reauthenticationError = errorMessage(error) }
  }

  private var finalSave: Task<Void, Never>?
  private var tasks: [Task<Void, Never>] = []
  private var initialTab: AppTab?
  var registrationPending = false

  func register(_ username: String, _ password: String) async {
    guard !busy else { return }
    busy = true
    registrationPending = false
    message = nil
    defer { busy = false }
    do {
      let client = try AIOBooksClient(server: ServerAddress(server))
      let result = try await client.register(username: username, password: password)
      registrationPending = result.ok && result.status == "pending"
      message = registrationPending
        ? "Registration submitted. You can sign in once the host approves your request."
        : "Registration status: " + result.status
    } catch { message = errorMessage(error) }
  }

  func updateUsername(_ username: String, for model: AppModel) {
    guard self.model === model else { return }
    model.username = username
    UserDefaults.standard.set(username, forKey: "aio.profile")
  }

  func restore() async {
    guard restoring, !busy else { return }
    defer {
      restoring = false
      if model == nil { LibrarySpotlight.shared.replace(with: []) }
    }
    #if DEBUG
      let args = ProcessInfo.processInfo.arguments
      func argument(_ key: String) -> String? {
        guard let i = args.firstIndex(of: "-" + key), i + 1 < args.count else { return nil }
        return args[i + 1]
      }
      server = argument("serverURL") ?? server
      if let tab = argument("tab")?.lowercased() {
        initialTab = AppTab.allCases.first {
          $0.rawValue.lowercased() == tab || String(describing: $0) == tab
        }
      }
      if let user = argument("username"), let password = argument("password") {
        await authenticate(user, password)
        return
      }
    #endif
    await authenticate()
  }
  func authenticate(_ user: String? = nil, _ password: String? = nil) async {
    guard !busy else { return }
    busy = true
    message = nil
    registrationPending = false
    defer { busy = false }
    await finalSave?.value
    finalSave = nil
    do {
      let address = try ServerAddress(server)
      let defaults = UserDefaults.standard
      if user == nil && defaults.bool(forKey: "aio.signedOut") { return }
      let name = user == nil ? defaults.string(forKey: "aio.profile") : nil
      let key = user == nil ? defaults.string(forKey: "aio.profileKey") ?? name : nil
      let client = try AIOBooksClient(server: address, store: KeychainSessionStore(), profile: key)
      let username: String
      let profileKey: String
      var offline = false
      var reauth = false
      if let user, let password {
        let signedIn = try await client.login(username: user, password: password)
        username = signedIn.username
        profileKey = signedIn.profileKey
      } else {
        let origin = address.url.absoluteString
        let storedKey = await client.storedProfileKey
        let storedName = await client.storedUsername
        let rememberedKey = key.flatMap { candidate in
          defaults.string(forKey: "aio.activeProfile") == origin + "\n" + candidate ? candidate : nil
        }
        guard let stable = storedKey ?? rememberedKey, let stored = storedName ?? name else { return }
        profileKey = stable
        do {
          let current = try await client.validateSession()
          guard current.profileKey == stable else { throw ClientError.sessionChanged }
          username = current.username
        } catch let error as URLError where error.isConnectivityFailure {
          username = stored
          offline = true
        } catch ClientError.unauthorized {
          username = stored
          offline = true
          reauth = true
        }
      }
      server = client.server.url.absoluteString
      let start = Preferences.load().start
      let model = try AppModel(
        client: client, username: username, profileKey: profileKey,
        tab: offline ? .library : initialTab ?? AppTab(rawValue: start) ?? .overview
      ) { [weak self] in
        guard let self, self.model?.client === client else { return }
        self.tasks.forEach { $0.cancel() }
        self.tasks.removeAll()
        if let previous = self.model {
          self.finalSave = Task {
            await previous.playback.pendingSave?.value
            await previous.progress.close()
            await previous.historySave?.value
          }
        }
        self.model = nil
        defaults.set(true, forKey: "aio.signedOut")
        defaults.removeObject(forKey: "aio.activeProfile")
        defaults.removeObject(forKey: "aio.profile")
        defaults.removeObject(forKey: "aio.profileKey")
        self.finalSave = Task { [save = self.finalSave] in
          async let logout: Void? = try? client.logout()
          await save?.value
          await LibrarySpotlight.shared.waitForUpdate()
          _ = await logout
        }
      }
      defaults.set(server, forKey: "serverOrigin")
      defaults.set(username, forKey: "aio.profile")
      defaults.set(profileKey, forKey: "aio.profileKey")
      defaults.set(server + "\n" + profileKey, forKey: "aio.activeProfile")
      defaults.removeObject(forKey: "aio.signedOut")
      await model.refreshPositions()
      model.offline = offline
      model.needsSignIn = reauth
      model.host = (try? await client.validateSession().host) ?? false
      self.model = model
      model.indexSpotlight()
      if offline { model.startOffline() }
      // Presenting a full-screen reader or player can hide the tab view.
      // Keep session work alive until sign-out regardless of view visibility.
      tasks = [
        Task { await model.playback.run() },
        Task { if !offline { await model.refreshLibrary() } },
        Task { await model.catalog.run(model) },
        Task { await model.tracking.run(model) },
        Task { await model.account.run(model) },
        Task { await model.settings.run(model) },
        Task {
          for await _ in await client.expirations {
            model.expired(ClientError.unauthorized(nil))
          }
        },
      ]
      initialTab = nil
    } catch ClientError.unauthorized(let rejected) where user != nil {
      let detail = rejected ?? "Sign-in failed."
      message = detail + " If you registered recently, ask the host whether your request was approved."
    } catch { message = errorMessage(error) }
  }
}
typealias LibraryItem = AIOBooksKit.LibraryItem
