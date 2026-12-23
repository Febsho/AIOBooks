import Foundation
import Testing
@testable import AIOBooksKit

private let origin = "https://books.example"
private func stored(_ name: String) -> StoredSession {
    StoredSession(sid: "sid-" + name, username: name, expiresAt: Date().addingTimeInterval(600))
}

@Test func profilesOnOneServerKeepSeparateSessions() async throws {
    let store = MemorySessionStore()
    store.save(stored("anna"), origin: origin + "\nanna")
    store.save(stored("ben"), origin: origin + "\nben")
    let server = try ServerAddress(origin)
    let anna = try AIOBooksClient(server: server, store: store, profile: "anna")
    let ben = try AIOBooksClient(server: server, store: store, profile: "ben")
    #expect(await anna.username == "anna")
    #expect(await ben.username == "ben")
}

@Test func sessionFromBeforeProfilesMovesToItsOwnerOnly() async throws {
    let store = MemorySessionStore()
    let server = try ServerAddress(origin)
    let key = server.url.absoluteString
    let old = stored("anna")
    store.save(old, origin: key)
    let ben = try AIOBooksClient(server: server, store: store, profile: "ben")
    #expect(await ben.storedUsername == nil)
    let anna = try AIOBooksClient(server: server, store: store, profile: "anna")
    #expect(await anna.username == "anna")
    #expect(store.load(origin: key) == nil)
    #expect(store.load(origin: key + "\nanna") == old)
}
