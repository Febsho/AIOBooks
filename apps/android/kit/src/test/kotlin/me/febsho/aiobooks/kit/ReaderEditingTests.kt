package me.febsho.aiobooks.kit

import kotlin.test.*
import kotlinx.coroutines.runBlocking
import java.util.Base64

class ReaderEditingTests {
    @Test fun boundedBubbleAndFallback() {
        fun offset(x: Int, y: Int) = (y * 22 + x) * 4
        for (closed in listOf(true, false)) {
            val pixels = ByteArray(22 * 22 * 4) { -1 }
            for (y in 0 until 22) for (x in 0 until 22) {
                val edge = closed && (x == 4 || x == 16 || y == 4 || y == 16)
                val i = offset(x, y)
                pixels[i] = if (edge) 0 else 240.toByte()
                pixels[i + 1] = if (edge) 0 else 230.toByte()
                pixels[i + 2] = if (edge) 0 else 210.toByte()
            }
            pixels[offset(10, 10)] = 0
            pixels[offset(6, 6)] = 236.toByte()
            pixels[offset(1, 1)] = 235.toByte()
            val original = pixels.copyOf()
            PanelEditing.empty(pixels, 22, listOf(CGRect(8, 8, 5, 5), CGRect(-10, -2, 1, 1)))
            assertEquals(240.toByte(), pixels[offset(10, 10)])
            assertEquals(210.toByte(), pixels[offset(10, 10) + 2])
            assertEquals((if (closed) 240 else 236).toByte(), pixels[offset(6, 6)])
            assertEquals(235.toByte(), pixels[offset(1, 1)])
            assertEquals(original[offset(4, 4)], pixels[offset(4, 4)])
            assertEquals(0.toByte(), original[offset(10, 10)])
        }
    }

    @Test fun cropAndReadingDirection() {
        assertEquals(CGRect(600, 500, 600, 1000), ComicPanel(0.5, 0.25, 0.5, 0.5).crop(1200, 2000))
        val lines = listOf(CGRect(10, 0, 20, 10), CGRect(50, 2, 20, 10), CGRect(0, 20, 20, 10))
        assertEquals(listOf(1, 0, 2), PanelEditing.ordered(lines, true))
        assertEquals(listOf(0, 1, 2), PanelEditing.ordered(lines, false))
    }

    @Test fun readerHeadingsAndFolders() {
        val contents = ReaderContents()
        contents.comic(listOf("10/a.jpg", "2/b.png", "2/a.jpg", "__MACOSX/foo.jpg", ".hidden.png"), 3)
        assertEquals(mapOf(0 to "2", 2 to "10"), contents.starts)
        contents.titles = setOf("an unexpected guest")
        assertEquals("An unexpected guest", contents.heading("12\nAn unexpected guest\nBody"))
        assertEquals("Chapter 4 — Rain", contents.heading("Chapter 4 — Rain"))
        assertNull(contents.heading("The chapter ends."))
    }

    @Test fun compressedNavigationEntries() = runBlocking {
        val comic = "UEsDBBQAAAAIAPJzll07UPFwNwAAAEgAAAANAAAAQ29taWNJbmZvLnhtbLNxzs/NTPbMS8u3swlITE8thlAKnrlA0lbJUEnBKT8/OzexKNtWKbgkvyhXSd/ORh+qUh+hGQBQSwECFAMUAAAACADyc5ZdO1DxcDcAAABIAAAADQAAAAAAAAAAAAAAgAEAAAAAQ29taWNJbmZvLnhtbFBLBQYAAAAAAQABADsAAABiAAAAAAA="
        val book = "UEsDBBQAAAAIAPJzll3ybWdmPQAAAEEAAAAIAAAAYm9vay5vcGazKUhMzk5MT7WzySxJzVUoKMovSC0qyUwttlXKSyxTUsgoSk2zVUrOzytJzSsp1qvIKMnNUdK3s9GH6QMAUEsDBBQAAAAIAPJzll0qo2RcKQAAACkAAAAOAAAAY29udGVudHMueGh0bWyzyUsss7NJVMgoSk2zVSpILCrRq8goyc1RsgsuyS/KtdFPtLPRB6kBAFBLAQIUAxQAAAAIAPJzll3ybWdmPQAAAEEAAAAIAAAAAAAAAAAAAACAAQAAAABib29rLm9wZlBLAQIUAxQAAAAIAPJzll0qo2RcKQAAACkAAAAOAAAAAAAAAAAAAACAAWMAAABjb250ZW50cy54aHRtbFBLBQYAAAAAAgACAHIAAAC4AAAAAAA="
        for (isComic in listOf(true, false)) {
            val zip = Base64.getDecoder().decode(if (isComic) comic else book)
            val contents = ReaderContents.archive(isComic, 3) { range ->
                if (range.startsWith("-")) zip else {
                    val (start, end) = range.split("-").map { it.toInt() }
                    zip.copyOfRange(start, end + 1)
                }
            }
            if (isComic) assertEquals("Storm", contents.starts[1])
            else assertEquals("Storm", contents.heading("Storm"))
        }
    }
}
