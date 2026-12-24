package me.febsho.aiobooks.kit

import kotlin.test.*

class AccountDataTests {
    private fun entry(seconds: Double, at: Long, hours: Map<String, Double>? = null) =
        ActivityHistory.Entry(seconds, 1, BookKind.ebook, "Story", at, hours)

    @Test fun devicesAddUpAndOnlyNewEntriesAreSent() {
        val own = ActivityHistory(mapOf("2026-12-24" to mapOf("a" to entry(10.0, 5, mapOf("8" to 10.0)), "b" to entry(1.0, 9))))
        val other = ActivityHistory(mapOf("2026-12-24" to mapOf("a" to entry(20.0, 7, mapOf("8" to 5.0, "9" to 15.0))),
            "2026-12-23" to mapOf("c" to entry(3.0, 1))))
        val sum = own.adding(other).days
        assertEquals(entry(30.0, 7, mapOf("8" to 15.0, "9" to 15.0)).copy(pages = 2), sum["2026-12-24"]?.get("a"))
        assertEquals(3.0, sum["2026-12-23"]?.get("c")?.seconds)
        assertEquals(9, own.latest)
        assertEquals(listOf(setOf("b")), own.changes(5).map { it.days["2026-12-24"]?.keys })
        assertTrue(own.changes(9).isEmpty())
        assertEquals(2, own.changes(0, limit = 1).size)
        assertEquals(setOf("b"), own.after(5).days["2026-12-24"]?.keys)
        assertTrue(own.after(9).days.isEmpty())
    }

    @Test fun bookmarksKeepLocalChangesUntilTheServerHasThem() {
        val mark = Bookmark(item = "a", page = 5, count = 20, label = "Page 6", text = "one")
        var shelf = BookmarkShelf().add(mark, 100).add(Bookmark(item = "a", page = 1, count = 20), 101)
        assertEquals(listOf(1, 5), shelf.bookmarks("a").map { it.page })
        val sent = shelf.unsent
        // Edited while the request runs, with a clock that did not move.
        shelf = shelf.edit(mark.id, "two", 100).merge(sent.map { it.copy(unsent = false) }, sent)
        assertEquals(listOf("two" to 101L), shelf.unsent.map { it.text to it.at })
        assertEquals(shelf, kitJson.decodeFromString(BookmarkShelf.serializer(), kitJson.encodeToString(BookmarkShelf.serializer(), shelf)))
        shelf = shelf.remove(mark.id, 200)
        assertEquals(1, shelf.bookmarks("a").size)
        assertEquals("""{"id":"${mark.id}","at":200,"deleted":true}""", shelf.unsent.single().body.toString())
    }

    @Test fun bookmarkFindsItsPlaceInAnotherLayout() {
        val mark = Bookmark(item = "a", page = 5, count = 20)
        assertEquals(listOf(5, 10, 0), listOf(20, 40, 3).map(mark::page))
        assertTrue(kitJson.decodeFromString(Bookmark.serializer(), """{"id":"abcdefgh","at":3,"deleted":true}""").deleted)
    }
}
