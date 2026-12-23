package me.febsho.aiobooks.kit

import kotlin.test.*
import kotlinx.coroutines.runBlocking

class FormatHandoffTests {
    @Test fun conservativeFormatPairs() {
        val audio = LibraryItem(id = "a", title = "L'Été – 2", author = "JEAN  Noël", kind = BookKind.audio)
        val book = LibraryItem(id = "b", title = "L'ete 2", author = "Jean Noel", kind = BookKind.ebook)
        assertEquals(book, FormatHandoff.counterpart(audio, listOf(book)))
        assertEquals(audio, FormatHandoff.counterpart(book, listOf(audio)))
        assertNull(FormatHandoff.counterpart(audio, listOf(book, book)))
        for ((title, author) in listOf("L'ete 3" to book.author, book.title to "Jean", "" to "", "x" to "Unknown Author")) {
            val item = book.copy(id = "c", title = title, author = author)
            assertNull(FormatHandoff.counterpart(audio, listOf(item)))
            assertNull(FormatHandoff.uniqueItem("", "", BookKind.ebook, listOf(item)))
        }
    }

    private fun speech(text: String) = text.split(" ").mapIndexed { i, word -> word to i.toDouble() }

    @Test fun noisyPassages() = runBlocking {
        val phrase = "the old man opened the door and looked out"
        val page = "Chapter Seven. $phrase across the river at the boats tied to the pier."
        val speech = speech("$phrase over the river at the little boats tied to the peer")
        assertEquals(2, FormatHandoff.locate(speech, 7.0, mapOf(1 to phrase, 2 to page))?.page)
        assertNull(FormatHandoff.locate(speech, 7.0, mapOf(1 to page, 2 to page)))
        assertNull(FormatHandoff.locate(speech, 7.0, mapOf(1 to "Chapter Seven. The boats sailed away.")))
        val again = "again again again again again again again again"
        assertNull(FormatHandoff.locate(listOf(again to 0.0), 0.0, mapOf(1 to again)))
    }

    @Test fun handoffAcrossPageBoundary() = runBlocking {
        val before = "a distant whistle sounded from the valley below us as we waited"
        val after = "suddenly two birds rose from the trees and vanished"
        val speech = speech("$before $after")
        val pages = mapOf(4 to before, 5 to after)
        val hit = assertNotNull(FormatHandoff.locate(speech, 15.0, pages))
        assertEquals(5, hit.page)
        assertEquals(12.0, hit.seconds)
        assertTrue(hit.correction(4, 60.0) < -60)
        assertTrue(hit.correction(6, 60.0) > 0)
        assertEquals(4, FormatHandoff.locate(speech, 6.0, pages)?.page)
        assertNull(FormatHandoff.locate(speech, 6.0, mapOf(5 to after)))
    }
}
