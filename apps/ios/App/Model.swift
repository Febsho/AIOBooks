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

enum Route: Hashable {
  case history, activity, settings, sync, trackers, backup, profiles
  case settingsTopic(SettingsTopic)
  case detail(Selection)
  case editor(String), author(AuthorPage), finished, collection(UUID), collections, downloads
  /// A title of the library, by its id.
  case owned(String)
  case titles(TitleList)
  /// The catalog search for a title.
  case search(String)
  struct Selection: Hashable {
    let id = UUID()
    let book: Book
    let source: String?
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
  init(tab: AppTab) { self.tab = tab }
  func push(_ route: Route) { paths[tab, default: []].append(route) }
  /// Opens on top of the page in front, so that going back returns to it.
  func search(_ title: String) { push(.search(title)) }
  func detail(_ book: Book, source: String? = nil) {
    push(.detail(.init(book: book, source: source)))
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
  let username: String
  let router: Router
  let progress: ProgressSync
  let accountID: String
  let covers: CoverCache
  var downloads: OfflineLibrary
  var offline = false
  var fractions: [String: Double] = [:]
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
    didSet { indexLibrary() }
  }
  private(set) var ownershipIndex: [String: [LibraryItem]] = [:]
  /// Every title once, with all its versions.
  private(set) var works: [LibraryWork] = []
  @ObservationIgnored private(set) var workIndex: [String: Int] = [:]
  private func indexLibrary() {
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
  private let endSession: (Bool) -> Void

  static func profileID(server: String, username: String) -> String {
    SHA256.hash(data: Data((server + "\n" + username).utf8))
      .map { String(format: "%02x", $0) }.joined()
  }

  init(client: AIOBooksClient, username: String, tab: AppTab, endSession: @escaping (Bool) -> Void)
    throws
  {
    self.client = client
    self.username = username
    self.router = Router(tab: tab)
    self.endSession = endSession
    let key = Self.profileID(server: client.server.url.absoluteString, username: username)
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
    covers = CoverCache(directory: directory.appending(path: "offline/covers"), items: cache.items)
    progress = try ProgressSync(
      client: client, account: username, store: FileProgressStore(url: file))
    indexLibrary()
    playback.attach(self)
  }

  func signOut() { finish(logout: true) }
  /// Ends this profile's app state but keeps it signed in for a later switch.
  func leave() { finish(logout: false) }
  private func finish(logout: Bool) {
    guard active else { return }
    router.media = nil
    playback.stop()
    for title in downloads.titles.values where !title.complete {
      BackgroundDownloads.shared.cancel(title.identity)
    }
    transfers.values.forEach { $0.cancel() }
    active = false
    widget.clear()
    playback.reading = nil
    endSession(logout)
  }
  @discardableResult func expired(_ error: Error) -> Bool {
    guard case ClientError.unauthorized = error else { return false }
    needsSignIn = true
    offline = true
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
      let items = try await client.library().items
      guard active, request == revision, !Task.isCancelled else { return }
      var ids = Set<String>()
      library = (items + downloads.titles.values.filter(\.complete).map(\.item)).filter { ids.insert($0.id).inserted }
      offline = false
      let previous = downloads.titles
      do { try downloads.update(library) } catch { report(error) }
      for (id, title) in previous where downloads.titles[id] == nil {
        BackgroundDownloads.shared.cancel(title.identity)
        downloadErrors[id] = nil
      }
      for id in transfers.keys where downloads.titles[id] == nil { cancelTransfer(id) }
      resumeDownloads()
      Task { await covers.update(library, client: client) }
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
  func open(_ item: LibraryItem, source: String? = nil, bookmark: Bookmark? = nil) {
    guard active, router.media == nil else { return }
    if offline && local(item.id) == nil {
      toast = "This title isn’t downloaded. Connect to download it."
      return
    }
    category = item.kind
    accentArtwork = item.cover
    if item.kind == .audio { playback.start(item, bookmark: bookmark) } else { playback.pause(); playback.preferReading() }
    router.media = MediaPresentation(item: item, source: source, bookmark: bookmark)
  }
  func openLibrary(folder: String) async {
    router.showLibrary()
    await refreshLibrary()
    guard active, !Task.isCancelled, router.tab == .library, router.paths[.library]?.isEmpty != false else { return }
    if let item = library.first(where: { $0.folder == folder }) {
      open(item)
    } else {
      toast = libraryError ?? "Title not found in My Library."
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
      _ = try await model.client.login(username: model.username, password: password)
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
  private var switching = false
  var profiles = Profile.load() { didSet { Profile.store(profiles) } }
  /// Fills the sign-in form when a profile needs its password again.
  var suggestedUser = ""
  var current: Profile? { model.map { Profile(server: server, username: $0.username) } }

  func switchTo(_ profile: Profile) async {
    guard !busy, profile != current else { return }
    restoring = true
    defer { restoring = false }
    switching = true
    model?.leave()
    switching = false
    server = profile.server
    suggestedUser = profile.username
    UserDefaults.standard.set(profile.server, forKey: "serverOrigin")
    UserDefaults.standard.set(profile.username, forKey: "aio.profile")
    await authenticate(profile: profile.username)
  }

  /// Sign-in form for another account. The current one stays signed in.
  func addProfile() {
    switching = true
    model?.leave()
    switching = false
    suggestedUser = ""
    message = nil
  }

  /// Creates the account on the server and keeps it ready to switch to on this device.
  func createProfile(_ username: String, _ password: String) async throws -> ServerAccounts {
    guard let model else { throw ClientError.unauthorized(nil) }
    let origin = model.client.server.url.absoluteString
    let accounts = try await model.client.addAccount(username: username, password: password)
    profiles.append(Profile(server: origin, username: username))
    // Best effort: without a session, the first switch asks for the password.
    if let client = try? AIOBooksClient(
      server: ServerAddress(origin), store: KeychainSessionStore(), profile: username)
    {
      _ = try? await client.login(username: username, password: password)
    }
    return accounts
  }

  /// Forgets a profile on this device. The account on the server stays.
  func forget(_ profile: Profile) {
    profiles.removeAll { $0 == profile }
    let id = AppModel.profileID(server: profile.server, username: profile.username)
    UserDefaults.standard.removeObject(forKey: "aio.remembered." + id)
    guard profile != current,
      let client = try? AIOBooksClient(
        server: ServerAddress(profile.server), store: KeychainSessionStore(), profile: profile.username)
    else { return }
    Task { try? await client.logout() }
  }

  func restore() async {
    guard restoring, !busy else { return }
    defer { restoring = false }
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
  func authenticate(_ user: String? = nil, _ password: String? = nil, profile: String? = nil) async {
    guard !busy else { return }
    busy = true
    message = nil
    defer { busy = false }
    do {
      let address = try ServerAddress(server)
      var name = user == nil ? profile ?? UserDefaults.standard.string(forKey: "aio.profile") : nil
      // An install from before profiles has one session without a name.
      if user == nil && name == nil {
        name = await (try AIOBooksClient(server: address, store: KeychainSessionStore())).storedUsername
      }
      let client = try AIOBooksClient(server: address, store: KeychainSessionStore(), profile: name)
      if user == nil { suggestedUser = name ?? "" }
      let username: String
      var offline = false
      var reauth = false
      if let user, let password {
        username = try await client.login(username: user, password: password).username
      } else {
        let storedIdentity = await client.storedUsername
        let lastProfile = UserDefaults.standard.string(forKey: "aio.activeProfile")
        guard let stored = storedIdentity ?? name.flatMap({ candidate in
          let origin = address.url.absoluteString
          let id = AppModel.profileID(server: origin, username: candidate)
          let remembered = UserDefaults.standard.bool(forKey: "aio.remembered." + id)
          return remembered || lastProfile == origin + "\n" + candidate ? candidate : nil
        }) else { return }
        do {
          let current = try await client.validateSession().username
          guard current == stored else { throw ClientError.sessionChanged }
          username = current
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
      UserDefaults.standard.set(server, forKey: "serverOrigin")
      UserDefaults.standard.set(username, forKey: "aio.profile")
      UserDefaults.standard.set(server + "\n" + username, forKey: "aio.activeProfile")
      let remembered = "aio.remembered." + AppModel.profileID(server: server, username: username)
      UserDefaults.standard.set(true, forKey: remembered)
      let signedIn = Profile(server: server, username: username)
      if !profiles.contains(signedIn) { profiles.append(signedIn) }
      suggestedUser = username
      let start = Preferences.load().start
      await finalSave?.value
      finalSave = nil
      let model = try AppModel(
        client: client, username: username,
        tab: offline ? .library : initialTab ?? AppTab(rawValue: start) ?? .overview
      ) { [weak self] logout in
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
        if logout {
          UserDefaults.standard.removeObject(forKey: "aio.activeProfile")
          UserDefaults.standard.removeObject(forKey: remembered)
          Task { try? await client.logout() }
        } else if !self.switching {
          self.message = "Please sign in again."
        }
      }
      await model.refreshPositions()
      model.offline = offline
      model.needsSignIn = reauth
      self.model = model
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
    } catch { message = errorMessage(error) }
  }
}
typealias LibraryItem = AIOBooksKit.LibraryItem
