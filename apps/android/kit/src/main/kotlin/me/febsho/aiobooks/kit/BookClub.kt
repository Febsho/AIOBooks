package me.febsho.aiobooks.kit

import java.text.BreakIterator
import java.util.UUID
import kotlinx.serialization.*
import kotlinx.serialization.descriptors.*
import kotlinx.serialization.encoding.*

internal fun String.characterCount(): Int {
    val iterator = BreakIterator.getCharacterInstance()
    iterator.setText(this)
    var count = 0
    while (iterator.next() != BreakIterator.DONE) count++
    return count
}

@Serializable
data class ClubTitle(val title: String, val author: String, val kind: BookKind) {
    val id get() = key
    val key get() = listOf(kind.rawValue, words(title).joinToString(" "), words(author).joinToString(" ")).joinToString("|")
}

@Serializable
class ClubProgress {
    private val values = mutableMapOf<String, Double>()
    fun furthest(book: ClubTitle) = values[book.key] ?: 0.0
    fun advance(marks: List<Pair<ClubTitle, Double>>): Boolean {
        var changed = false
        for ((book, value) in marks) {
            if (value in 0.0..1.0 && value > furthest(book)) {
                values[book.key] = value
                changed = true
            }
        }
        return changed
    }
}

sealed class ClubError(val rawValue: String) : Exception(rawValue) {
    val errorDescription get() = rawValue
    object invalid : ClubError("Invalid Book club file or note.")
    object mismatch : ClubError("These notes belong to a different title, author or format.")
    object full : ClubError("Note limit reached. Delete some notes first.")
    object large : ClubError("Book club files must be 256 KB or smaller.")
}

internal object UUIDCodec : KSerializer<UUID> {
    override val descriptor = PrimitiveSerialDescriptor("UUID", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: UUID) = encoder.encodeString(value.toString().uppercase())
    override fun deserialize(decoder: Decoder): UUID {
        val value = decoder.decodeString()
        require(value.isUUID())
        return UUID.fromString(value)
    }
}

@Serializable
class ClubNotes {
    @Serializable data class Note(@Serializable(with = UUIDCodec::class) val id: UUID,
                                  val progress: Double, val label: String, val text: String)
    @Serializable data class Entry(val note: Note, val sender: String?) {
        val id get() = note.id
        fun visible(at: Double) = sender == null || at >= note.progress
    }
    @Serializable private data class Payload(val version: Int, val book: ClubTitle, val name: String, val notes: List<Note>)
    var entries: List<Entry> = emptyList()
        private set

    companion object {
        const val byteLimit = 256 * 1024
        private val control = Regex("""[\p{Cc}\p{Cf}]""")
        private fun valid(value: String, limit: Int) = value.byteCount <= limit * 4 &&
            value.characterCount() <= limit && value.isNotBlank() && !control.containsMatchIn(value)
        fun validName(name: String) = valid(name, 40)
        private fun validate(note: Note) {
            if (note.progress !in 0.0..1.0 || !valid(note.label, 80) || !valid(note.text.replace('\n', ' '), 500))
                throw ClubError.invalid
        }
        private fun decode(data: ByteArray): Payload {
            if (data.size > byteLimit) throw ClubError.large
            val file = try { kitJson.decodeFromString<Payload>(data.decodeToString(throwOnInvalidSequence = true)) }
                catch (_: Exception) { throw ClubError.invalid }
            val book = file.book
            if (file.version != 1 || file.notes.size !in 1..100 || !validName(file.name) || !valid(book.title, 300) ||
                book.author.isNotEmpty() && !valid(book.author, 200) ||
                book.kind !in listOf(BookKind.audio, BookKind.comic, BookKind.ebook, BookKind.manga) ||
                "||" in book.key) throw ClubError.invalid
            file.notes.forEach(::validate)
            return file
        }
        fun title(data: ByteArray) = decode(data).book
    }

    fun add(text: String, progress: Double, label: String) {
        val note = Note(UUID.randomUUID(), progress, label, text)
        validate(note)
        if (entries.count { it.sender == null } >= 100) throw ClubError.full
        entries += Entry(note, null)
    }
    fun delete(id: UUID) { entries = entries.filterNot { it.id == id } }
    fun export(book: ClubTitle, name: String): ByteArray {
        val notes = entries.filter { it.sender == null }.map { it.note }
        val data = kitJson.encodeToString(Payload(1, book, name, notes)).encodeToByteArray()
        decode(data)
        return data
    }
    fun merge(data: ByteArray, book: ClubTitle) {
        val file = decode(data)
        if (file.book.key != book.key) throw ClubError.mismatch
        val seen = entries.mapTo(mutableSetOf()) { it.id }
        val incoming = file.notes.filter { seen.add(it.id) }
        if (entries.count { it.sender != null } + incoming.size > 500) throw ClubError.full
        entries += incoming.map { Entry(it, file.name) }
    }
}
