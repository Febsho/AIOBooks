package me.febsho.aiobooks.kit

import kotlin.test.*
import kotlinx.serialization.json.*

class BookClubTests {
    private val book = ClubTitle("Café — Noir", "A. Writer", BookKind.ebook)

    @Test fun clubMergeAndUnlock() {
        val mine = ClubNotes()
        val theirs = ClubNotes()
        mine.add("Secret", 0.42, "Page 42")
        val data = mine.export(book, "Sam")
        val match = ClubTitle("CAFE noir", "a writer", BookKind.ebook)
        repeat(2) { theirs.merge(data, match) }
        val entry = theirs.entries.single()
        assertFalse(entry.visible(0.419))
        assertTrue(entry.visible(0.42))
        assertTrue(mine.entries.first().visible(0.0))
        mine.merge(data.decodeToString().replace("Secret", "Edited").encodeToByteArray(), book)
        assertEquals("Secret", mine.entries.first().note.text)
        theirs.add("Reply", 0.0, "Page 1")
        mine.merge(theirs.export(match, "Sam"), book)
        assertEquals(2, mine.entries.size)
        theirs.delete(entry.id)
        assertEquals(1, theirs.entries.size)
        assertFailsWith<ClubError.mismatch> { mine.merge(data, book.copy(kind = BookKind.audio)) }
        assertFailsWith<ClubError.mismatch> { mine.merge(data, book.copy(author = "Other")) }
    }

    @Test fun clubValidation() {
        val notes = ClubNotes()
        for (value in listOf(Double.NaN, -1.0, 1.01))
            assertFailsWith<ClubError.invalid> { notes.add("A", value, "1") }
        notes.add("A", 1.0, "1")
        val file = kitJson.parseToJsonElement(notes.export(book, "Sam").decodeToString()).jsonObject
        val note = file.getValue("notes").jsonArray.first().jsonObject
        fun reject(list: List<JsonElement>) {
            val data = JsonObject(file + ("notes" to JsonArray(list))).toString().encodeToByteArray()
            assertFailsWith<ClubError.invalid> { notes.merge(data, book) }
        }
        for (field in listOf("progress" to JsonPrimitive(-1), "text" to JsonPrimitive("a".repeat(501)),
            "label" to JsonPrimitive(""))) reject(listOf(note, JsonObject(note + field)))
        reject(List(101) { note })
        assertFailsWith<ClubError.large> { notes.merge(ByteArray(ClubNotes.byteLimit + 1), book) }
        assertEquals(1, notes.entries.size)
    }

    @Test fun clubProgressSurvivesRewindAndReload() {
        val progress = ClubProgress()
        val audio = book.copy(kind = BookKind.audio)
        assertTrue(progress.advance(listOf(book to 0.1, audio to 0.25, book to 0.42)))
        val restored = kitJson.decodeFromString<ClubProgress>(kitJson.encodeToString(progress))
        assertFalse(restored.advance(listOf(book to 0.2, book to Double.NaN, book to 1.5)))
        assertEquals(0.42, restored.furthest(ClubTitle("Cafe Noir", "A Writer", BookKind.ebook)))
        assertEquals(0.25, restored.furthest(audio))
    }
}
