import Foundation
import Testing
@testable import AIOBooksKit

@Test func profilePreferencesKeepEditsDuringSyncAndMergeTombstones() throws {
    var values = ProfilePreferences()
    #expect(Bool(values.set(GoalPreferences(minutes: 30), for: "goal", at: 100)))
    let sent = values.batch()
    #expect(Bool(values.set(GoalPreferences(minutes: 45), for: "goal", at: 100)))
    values.merge(.init(rev: 2, values: sent), sent: sent)
    #expect(values.revision == 2)
    #expect(values.get("goal", as: GoalPreferences.self)?.minutes == 45)
    #expect(values.pending["goal"]?.at == 101)
    values.merge(.init(rev: 3, values: ["goal": .init(value: .null, at: 200)]), sent: [:])
    #expect(values.get("goal", as: GoalPreferences.self) == nil)
    #expect(values.pending.isEmpty)
    #expect(!Bool(values.set("invalid key", for: "Library:", at: 1)))
    #expect(try JSONDecoder().decode(ProfilePreferences.self, from: JSONEncoder().encode(values)) == values)
}

@Test func preferenceBatchFitsTheServerRequestLimit() throws {
    var values = ProfilePreferences()
    for i in 0..<4 {
        #expect(Bool(values.set(String(repeating: "a", count: 25_000), for: "collection.test\(i)", at: 100)))
    }
    let batch = values.batch()
    #expect(batch.count == 2)
    struct Body: Encodable { let since: Int; let changes: [String: PreferenceEntry] }
    #expect(try JSONEncoder().encode(Body(since: 0, changes: batch)).count < 65_536)
    values.merge(.init(rev: 1, values: batch), sent: batch)
    #expect(values.pending.count == 2)
    #expect(values.batch().count == 2)
}

@Test func collectionsAndHomeUseTheSharedJSONSchema() throws {
    let collection = BookCollection(name: "Read next", items: ["book-1", "book-2"], created: 90)
    var values = ProfilePreferences()
    #expect(Bool(values.set(collection, for: collection.key, at: 100)))
    #expect(values.collections == [collection])
    let wire = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(collection)) as? [String: Any])
    #expect(Set(wire.keys) == ["name", "items", "created"])
    #expect(Bool(values.set(nil as BookCollection?, for: collection.key, at: 101)))
    #expect(values.collections.isEmpty)
    #expect(values.batch()[collection.key]?.value == .null)
    let home = HomePreferences(order: ["library", "unknown", "library", "goal"], hidden: ["recent"])
    #expect(home.ordered == ["library", "goal", "continue", "stats", "recent", "next", "downloads", "collections", "wishlist", "finished"])
}

@Test func lastPageRequiresATurnAndEnoughDistinctPages() {
    var progress = ReadingCoverage()
    #expect(!Bool(progress.see(file: 0, count: 10, pages: [9], files: 1, turned: false)))
    #expect(!Bool(progress.see(file: 0, count: 10, pages: [8, 9], files: 1, turned: true)))
    #expect(!Bool(progress.see(file: 0, count: 10, pages: [0, 1, 2, 3], files: 1, turned: false)))
    #expect(Bool(progress.see(file: 0, count: 10, pages: [8, 9], files: 1, turned: true)))
    #expect(Bool(progress.see(file: 0, count: 20, pages: [19], files: 1, turned: true)))
    var short = ReadingCoverage()
    #expect(Bool(short.see(file: 0, count: 4, pages: [3], files: 1, turned: true)))
}

@Test func multiFileCompletionUsesCoverageOfTheWholeTitle() {
    var progress = ReadingCoverage()
    #expect(!Bool(progress.see(file: 1, count: 4, pages: [0, 1, 2, 3], files: 2, turned: true)))
    #expect(!Bool(progress.see(file: 0, count: 6, pages: [0, 1], files: 2, turned: true)))
    #expect(Bool(progress.see(file: 1, count: 4, pages: [3], files: 2, turned: true)))
}

@Test func listeningCoverageExcludesJumpsAndRepeatedTime() throws {
    var progress = ListeningCoverage()
    progress.hear(file: 0, from: 0, to: 25)
    progress.hear(file: 0, from: 0, to: 25)
    progress.hear(file: 1, from: 20, to: 39)
    #expect(!progress.finished(duration: 100, naturalEnd: true))
    progress.hear(file: 0, from: 20, to: 31)
    #expect(!progress.finished(duration: 100, naturalEnd: false))
    #expect(progress.finished(duration: 100, naturalEnd: true))
    #expect(try JSONDecoder().decode(ListeningCoverage.self, from: JSONEncoder().encode(progress)) == progress)
}

@Test func offlineSearchFindsMatchingTextWithoutCaseOrAccentSensitivity() {
    let matches = BookSearch.matches("cafe au lait", in: "A Café au\nlait arrives. Café au lait again.", page: 6)
    #expect(matches.count == 2)
    #expect(matches.first?.match == "Café au lait")
    #expect(matches.first?.before == "A ")
    #expect(matches.last?.page == 6)
}
