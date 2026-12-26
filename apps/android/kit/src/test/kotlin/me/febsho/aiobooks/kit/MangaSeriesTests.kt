package me.febsho.aiobooks.kit

import kotlin.test.*

class MangaSeriesTests {
    private fun chapter(number: String?, volume: String? = null, id: String = number ?: "special") =
        LibraryItem(id = id, title = "Trail $id", kind = BookKind.manga,
            chapter = MangaChapter("series-trail", "Trail", "Mira", number, volume))

    @Test fun serverFolderAndLaterOfflineDownloadsKeepOneIdentity() {
        val one = chapter("1")
        val two = chapter("2")
        val other = chapter("1", id = "unrelated").copy(chapter = MangaChapter("series-other", "Other"))
        val standalone = LibraryItem(id = "novel", kind = BookKind.ebook)
        val server = MangaSeries("series-trail", "Trail", "Mira", "/library/series/series-trail/cover", listOf(one.id))
        val items = listOf(one, two, standalone, other)
        val cached = kitJson.decodeFromString<List<LibraryItem>>(kitJson.encodeToString(items))
        val folders = mangaFolders(cached, listOf(server))
        assertEquals(2, folders.size)
        assertEquals(server.copy(chapters = listOf(one.id, two.id), kind = "manga"), folders.first())
        assertEquals(folders.first(), mangaFolders(cached).first())
        assertEquals(listOf(two.id), mangaFolders(listOf(two), listOf(server)).single().chapters)
    }

    @Test fun chaptersAreSortedNumericallyAndGapsIncludeCatalogDecimals() {
        val items = listOf(chapter("4"), chapter(null), chapter("1.50"), chapter("3", "2", "vol2"),
            chapter("3", "1", "vol1"), chapter("1"))
        assertEquals(listOf("1", "1.50", "vol1", "vol2", "4", "special"), orderedChapters(items).map { it.id })
        assertEquals(listOf("2", "2.5", "5"), mangaGaps(items, listOf("2.50", "1.5", "4", "5", "invalid")))
    }

    @Test fun continueUsesLatestUnreadProgressThenFirstUnreadInOrder() {
        val chapters = listOf(chapter("3"), chapter("1"), chapter("2"))
        val positions = mutableMapOf(
            "1" to Position(at = 50, done = 1.0, fileDone = false),
            "2" to Position(at = 40, reset = true),
            "3" to Position(at = 20, done = .3),
        )
        assertEquals("3", continueChapter(chapters) { positions[it.id] }?.id)
        positions["3"] = Position(at = 60, done = 1.0)
        assertEquals("2", continueChapter(chapters) { positions[it.id] }?.id)
        positions["2"] = Position(done = 1.0)
        assertNull(continueChapter(chapters) { positions[it.id] })
    }

    @Test fun chapterDetailsDecodeWithProgressAndKeepPhysicalIDs() {
        val data = kitJson.decodeFromString<MangaSeriesResponse>("""{
            "series":{"chapters":[{"id":"release-1","kind":"manga","cover":"/media/release-1/cover",
            "chapter":{"id":"series-trail","title":"Trail","number":"1","volume":null},
            "read":true,"progress":{"at":10,"done":1,"fileDone":true}}]},
            "gaps":["2","2.5"]
        }""")
        val item = assertNotNull(data.series).chapters.single()
        assertTrue(item.progress.chapterRead())
        assertEquals("release-1", item.id)
        assertEquals("series-trail", item.chapter?.id)
        assertEquals(listOf("2", "2.5"), data.gaps)
    }
}
