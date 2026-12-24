import Foundation
import Testing
@testable import AIOBooksKit

struct AccountDataTests {
    private func entry(_ seconds: Double, at: Int64, hours: [String: Double]? = nil) -> ActivityHistory.Entry {
        .init(seconds: seconds, pages: 1, kind: .ebook, title: "Story", at: at, hours: hours)
    }

    @Test func devicesAddUpAndOnlyNewEntriesAreSent() {
        let own = ActivityHistory(days: ["2026-12-24": ["a": entry(10, at: 5, hours: ["8": 10]), "b": entry(1, at: 9)]])
        let other = ActivityHistory(days: ["2026-12-24": ["a": entry(20, at: 7, hours: ["8": 5, "9": 15])],
                                           "2026-12-23": ["c": entry(3, at: 1)]])
        let sum = own.adding(other)
        #expect(sum.days["2026-12-24"]?["a"]?.seconds == 30)
        #expect(sum.days["2026-12-24"]?["a"]?.pages == 2)
        #expect(sum.days["2026-12-24"]?["a"]?.at == 7)
        #expect(sum.days["2026-12-24"]?["a"]?.hours == ["8": 15, "9": 15])
        #expect(sum.days["2026-12-23"]?["c"]?.seconds == 3)
        #expect(own.latest == 9)
        #expect(own.changes(since: 5).map { $0.days["2026-12-24"]?.keys.sorted() } == [["b"]])
        #expect(own.changes(since: 9).isEmpty)
        #expect(own.changes(since: 0, limit: 1).count == 2)
        var cleared = own
        cleared.remove(through: 5)
        #expect(cleared.days["2026-12-24"]?.keys.sorted() == ["b"])
        cleared.remove(through: 9)
        #expect(cleared.days.isEmpty)
    }

    @Test func bookmarksKeepLocalChangesUntilTheServerHasThem() throws {
        var shelf = BookmarkShelf()
        let mark = Bookmark(item: "a", file: 0, page: 5, count: 20, label: "Page 6", text: "one")
        shelf.add(mark, now: 100)
        shelf.add(.init(item: "a", file: 0, page: 1, count: 20, label: "Page 2", text: ""), now: 101)
        #expect(shelf.bookmarks(of: "a").map(\.page) == [1, 5])
        let sent = shelf.unsent
        #expect(sent.count == 2)
        // Edited while the request runs, with a clock that did not move.
        shelf.edit(mark.id, text: "two", now: 100)
        var answer = sent
        for i in answer.indices { answer[i].unsent = false }
        shelf.merge(answer, sent: sent)
        #expect(shelf.unsent.map(\.text) == ["two"])
        #expect(shelf.unsent.first?.at == 101)
        let copy = try JSONDecoder().decode(BookmarkShelf.self, from: JSONEncoder().encode(shelf))
        #expect(copy == shelf)
        shelf.remove(mark.id, now: 200)
        #expect(shelf.bookmarks(of: "a").count == 1)
        #expect(shelf.unsent.first?.body == ["id": .string(mark.id), "at": .integer(200), "deleted": .bool(true)])
    }

    @Test func bookmarkFindsItsPlaceInAnotherLayout() throws {
        let mark = Bookmark(item: "a", file: 0, page: 5, count: 20, label: "", text: "")
        #expect(mark.page(of: 20) == 5)
        #expect(mark.page(of: 40) == 10)
        #expect(mark.page(of: 3) == 0)
        let deleted = try JSONDecoder().decode(Bookmark.self, from: Data(#"{"id":"abcdefgh","at":3,"deleted":true}"#.utf8))
        #expect(deleted.deleted && deleted.item.isEmpty)
    }
}
