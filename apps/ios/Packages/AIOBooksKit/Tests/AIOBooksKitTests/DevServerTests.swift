import Foundation
import Testing
import AIOBooksKit

@Test(.enabled(if: ProcessInfo.processInfo.environment["AIOBOOKS_TEST_URL"] != nil))
func devServerIntegration() async throws {
    let environment = ProcessInfo.processInfo.environment
    let address = try ServerAddress(try #require(environment["AIOBOOKS_TEST_URL"]))
    let username = environment["AIOBOOKS_TEST_USERNAME"] ?? "tester"
    let password = environment["AIOBOOKS_TEST_PASSWORD"] ?? "tester-local-only"
    let store = MemorySessionStore()
    let client = try AIOBooksClient(server: address, store: store)
    let login = try await client.login(username: username, password: password)
    #expect(login.username == username)
    // Login saves by profile, including when started without a profile.
    let key = address.url.absoluteString + "\n" + username
    let originalSession = try #require(store.load(origin: key))
    let restored = try AIOBooksClient(server: address, store: store, profile: username)
    #expect(try await restored.validateSession().username == username)

    let catalog = try await restored.catalog(kind: .audio)
    let book = try #require(catalog.groups.flatMap(\.items).first)
    #expect(try await restored.detail(id: book.id).book?.id == book.id)
    _ = try await restored.ratings(ids: [book.id])
    _ = try await restored.recommendations(kind: .audio)
    _ = try await restored.jobs()
    _ = try await restored.connections()
    _ = try await restored.aidokuSources()
    _ = try await restored.trackingStatus()
    _ = try await restored.syncStatus()

    let library = try await restored.library()
    let audio = try #require(library.items.first { $0.title == "The Lantern Signal" })
    #expect(audio.files.count == 3)
    let media = try await restored.media(itemID: audio.id, file: 0, range: "bytes=0-63")
    #expect(media.response.statusCode == 206)
    #expect(media.response.value(forHTTPHeaderField: "Content-Range")?.hasPrefix("bytes 0-63/") == true)
    #expect(media.data.count == 64)
    #expect(try await restored.libraryCover(itemID: audio.id).data.isEmpty == false)
    let timeline = try await restored.timeline(itemID: audio.id)
    #expect(timeline.tracks.count == audio.files.count)
    if timeline.tracks.allSatisfy({ $0 != nil }) {
        #expect(PlaybackTimeline(tracks: timeline.tracks)?.chapters.count ?? 0 >= 4)
    }
    #expect(try await restored.readMetadata(itemID: audio.id).values["title"] == audio.title)

    let comic = try #require(library.items.first { $0.kind == .comic })
    let page = try await restored.readerPage(itemID: comic.id, file: 0, page: 0)
    #expect(page.count > 0)
    #expect(page.inlineImage?.isEmpty == false)
    #expect(try await restored.readerImage(itemID: comic.id, file: 0, page: 0).response.statusCode == 200)
    let textItem = try #require(library.items.first { $0.files.first?.name.hasSuffix(".txt") == true })
    #expect(try await restored.readerPage(itemID: textItem.id, file: 0, page: 0).text.isEmpty == false)

    for item in library.items where item.kind != .audio {
        let options = ReaderOptions(width: 800, layout: "360x640x17")
        let first = try await restored.readerPage(itemID: item.id, file: 0, page: 0, options: options)
        #expect(first.count > 0)
        #expect(first.inlineImage != nil || !first.text.isEmpty)
    }
    for kind in [BookKind.ebook, .comic, .manga] {
        let groups = try await restored.catalog(kind: kind).groups
        if let title = groups.flatMap(\.items).first, kind != .ebook {
            _ = try await restored.chapters(id: title.id, language: "", offset: 0, menu: true)
            if kind == .manga { _ = try await restored.chapterList(id: title.id) }
        }
    }
    _ = try await restored.search(query: book.title, kind: .audio, language: "", catalogID: book.id)

    let sync = try ProgressSync(client: restored, account: username)
    try await sync.save(itemID: audio.id, kind: .audio, position: .init(done: 0.12, value: 1.25))
    _ = try await sync.synchronize(itemID: audio.id)
    #expect(await sync.position(for: audio.id)?.value == 1.25)
    #expect(await sync.snapshot.pending.isEmpty)
    try await sync.reset(itemID: audio.id)
    _ = try await sync.synchronize(itemID: audio.id)
    #expect(await sync.position(for: audio.id) == nil)
    #expect(await sync.snapshot.positions[audio.id]?.reset == true)
    try await restored.logout()

    store.save(originalSession, origin: key)
    let expired = try AIOBooksClient(server: address, store: store, profile: username)
    await #expect(throws: ClientError.unauthorized(nil)) { try await expired.media(itemID: audio.id, file: 0) }
    #expect(await expired.username == nil)
    try await expired.login(username: username, password: password)
    #expect(try await expired.validateSession().username == username)
    try await expired.logout()
}
