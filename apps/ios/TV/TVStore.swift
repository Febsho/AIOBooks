import AIOBooksKit
import SwiftUI

/// The account, the library and the saved places of the signed-in listener.
@Observable @MainActor final class TVStore {
  private(set) var client: AIOBooksClient?
  private(set) var username = ""
  private(set) var library: [LibraryItem] = []
  private(set) var positions: [String: Position] = [:]
  private(set) var catalog: [BookKind: [CatalogGroup]] = [:]
  private(set) var restoring = true
  private(set) var busy = false
  var message: String?
  var screen: TVScreen?
  var server = UserDefaults.standard.string(forKey: "tv.server") ?? ""
  private var sync: ProgressSync?

  func restore() async {
    guard restoring else { return }
    defer { restoring = false }
    #if DEBUG
    // Lets a simulator sign in without typing. Release builds do not have this.
    let environment = ProcessInfo.processInfo.environment
    if let address = environment["AIO_SERVER"], let name = environment["AIO_USER"],
       let secret = environment["AIO_PASSWORD"] {
      server = address
      await signIn(username: name, password: secret)
      return
    }
    #endif
    guard !server.isEmpty, let profile = UserDefaults.standard.string(forKey: "tv.profile") else { return }
    do {
      let client = try AIOBooksClient(server: ServerAddress(server), store: KeychainSessionStore(), profile: profile)
      guard await client.username != nil else { return }
      let user = try await client.validateSession()
      try await open(client, user)
    } catch { report(error) }
  }

  func signIn(username: String, password: String) async {
    busy = true
    defer { busy = false }
    do {
      let client = try AIOBooksClient(server: ServerAddress(server), store: KeychainSessionStore())
      let user = try await client.login(username: username, password: password)
      UserDefaults.standard.set(server, forKey: "tv.server")
      UserDefaults.standard.set(user.profileKey, forKey: "tv.profile")
      try await open(client, user)
    } catch ClientError.unauthorized(let reason) {
      message = reason ?? "Wrong username or password."
    } catch ClientError.invalidServerURL {
      message = "Enter the address of your server. It has to start with https."
    } catch { report(error) }
  }

  private func open(_ client: AIOBooksClient, _ user: UserSession) async throws {
    // A television keeps nothing for certain, so the places live on the server and only pass through here.
    let file = URL.cachesDirectory.appending(path: "progress-\(user.profileKey).json")
    sync = try ProgressSync(client: client, account: user.profileKey, store: FileProgressStore(url: file))
    username = user.username
    self.client = client
    await refresh()
  }

  func signOut() async {
    try? await client?.logout()
    UserDefaults.standard.removeObject(forKey: "tv.profile")
    await sync?.close()
    sync = nil
    client = nil
    library = []
    positions = [:]
    catalog = [:]
    screen = nil
  }

  func refresh() async {
    guard let client else { return }
    do {
      library = try await client.library().items
      _ = try await sync?.synchronize()
      positions = await sync?.snapshot.positions ?? [:]
    } catch { report(error) }
  }

  func load(_ kind: BookKind) async {
    guard let client else { return }
    do {
      catalog[kind] = try await client.catalog(kind: kind).groups.filter { !$0.items.isEmpty }
    } catch {
      catalog[kind] = catalog[kind] ?? []
      report(error)
    }
  }

  func position(_ id: String) -> Position? {
    guard let mark = positions[id], mark.reset != true else { return nil }
    return mark
  }

  func save(_ item: LibraryItem, _ position: Position) async {
    guard let sync else { return }
    do {
      guard try await sync.save(itemID: item.id, kind: item.kind, position: position) else { return }
      positions = await sync.snapshot.positions
      try await sync.flush()
    } catch {
      // The place stays queued and is sent with the next save.
    }
  }

  /// Titles you began, the latest first.
  var continuing: [LibraryItem] {
    library.filter { position($0.id).map { $0.done < 0.99 } ?? false }
      .sorted { (positions[$0.id]?.at ?? 0) > (positions[$1.id]?.at ?? 0) }
  }

  var recent: [LibraryItem] { library.sorted { $0.added > $1.added } }

  func owned(_ book: Book) -> LibraryItem? {
    library.first { $0.catalogId == book.id && $0.kind == book.kind }
      ?? library.first { $0.kind == book.kind && $0.title.caseInsensitiveCompare(book.title) == .orderedSame
        && (book.author.isEmpty || $0.author.caseInsensitiveCompare(book.author) == .orderedSame) }
  }

  func open(_ item: LibraryItem) {
    screen = item.kind == .audio ? .player(item) : .reader(item)
  }

  func report(_ error: Error) {
    switch error {
    case is CancellationError: return
    case ClientError.unauthorized:
      message = "You were signed out. Sign in again."
      client = nil
    case ClientError.http(_, let text), ClientError.exists(let text):
      message = text ?? "The server could not do that."
    case let error as URLError:
      if error.code != .cancelled { message = error.localizedDescription }
    default:
      message = "Something went wrong."
    }
  }
}
