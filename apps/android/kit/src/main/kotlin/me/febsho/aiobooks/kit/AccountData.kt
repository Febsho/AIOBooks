package me.febsho.aiobooks.kit

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.*
import java.util.UUID

/** A place in a title with an optional note. Synced between the devices of one profile. */
@Serializable
data class Bookmark(
    val id: String = UUID.randomUUID().toString(), val item: String = "", val file: Int = 0,
    /** Page index and page count of the layout in which it was made. */
    val page: Int = 0, val count: Int = 0,
    /** Position inside the file, 0 to 1. Other layouts have other page numbers. */
    val place: Double = if (count > 0) (page.toDouble() / count).coerceIn(0.0, 1.0) else 0.0,
    val label: String = "", val text: String = "", val created: Long = 0, val at: Long = 0,
    val deleted: Boolean = false,
    /** Not on the server yet. Never sent. */
    val unsent: Boolean = false,
    /** Set for a saved quote, with the title it is from. */
    val quote: String = "", val title: String = "", val author: String = "",
) {
    /** The page this place has in a layout with [total] pages. */
    fun page(total: Int): Int =
        if (total <= 0) 0 else (if (count == total) page else (place * total + 1e-6).toInt()).coerceIn(0, total - 1)

    internal val body: JsonObject
        get() = buildJsonObject {
            put("id", id)
            put("at", at)
            if (deleted) { put("deleted", true); return@buildJsonObject }
            put("item", item); put("file", file); put("page", page); put("count", count); put("place", place)
            put("label", label.take(200)); put("text", text); put("created", created)
            if (quote.isNotEmpty()) { put("quote", quote.take(2000)); put("title", title.take(300)); put("author", author.take(200)) }
        }
}

/** All bookmarks of a profile, usable offline. The newest change of a bookmark wins. */
@Serializable
data class BookmarkShelf(private val rows: Map<String, Bookmark> = emptyMap()) {
    fun bookmarks(item: String) = rows.values.filter { !it.deleted && it.item == item }
        .sortedWith(compareBy({ it.file }, { it.place }, { it.created }, { it.id }))

    val quotes: List<Bookmark>
        get() = rows.values.filter { !it.deleted && it.quote.isNotEmpty() }.sortedByDescending { it.created }

    /** Small enough for one request, whatever the notes hold. */
    val unsent: List<Bookmark>
        get() = rows.values.filter { it.unsent }.sortedWith(compareBy({ it.at }, { it.id })).take(3)

    private fun put(bookmark: Bookmark, now: Long) = copy(rows = rows + (bookmark.id to
        bookmark.copy(at = maxOf(now, (rows[bookmark.id]?.at ?: 0) + 1), unsent = true)))

    fun add(bookmark: Bookmark, now: Long = System.currentTimeMillis()) =
        put(bookmark.copy(created = now, text = bookmark.text.take(NOTE_LIMIT)), now)

    fun edit(id: String, text: String, now: Long = System.currentTimeMillis()) =
        rows[id]?.takeIf { !it.deleted }?.let { put(it.copy(text = text.take(NOTE_LIMIT)), now) } ?: this

    fun remove(id: String, now: Long = System.currentTimeMillis()) =
        rows[id]?.let { put(it.copy(deleted = true), now) } ?: this

    /** Takes over the server's list, except for what changed here while the request was running. */
    fun merge(remote: List<Bookmark>, sent: List<Bookmark>): BookmarkShelf {
        val answered = sent.associate { it.id to it.at }
        return copy(rows = remote.associateBy { it.id } + rows.filterValues { it.unsent && answered[it.id] != it.at })
    }

    companion object { const val NOTE_LIMIT = 4000 }
}

/** What the other devices of this profile recorded, and when history was last cleared for all of them. */
@Serializable
class ActivityReply(val others: ActivityHistory = ActivityHistory(), val cleared: Long = 0,
                    /** Titles taken out of the statistics, with the moment. */
                    val removed: Map<String, Long> = emptyMap(),
                    /** Titles of the history, also those that left the library. */
                    val titles: Map<String, StatTitle> = emptyMap())

@Serializable
data class StatTitle(val title: String = "", val author: String = "")

@Serializable
private class BookmarkReply(val bookmarks: List<Bookmark>)

suspend fun AIOBooksClient.syncBookmarks(changes: List<Bookmark>, account: String): List<Bookmark> =
    post<BookmarkReply>("/bookmarks", buildJsonObject { put("changes", JsonArray(changes.map { it.body })) }, account).bookmarks

suspend fun AIOBooksClient.syncActivity(days: ActivityHistory = ActivityHistory(), device: String,
                                        clear: Boolean = false, account: String): ActivityReply =
    post("/stats", buildJsonObject {
        put("device", device)
        put("days", kitJson.encodeToJsonElement(ActivityHistory.serializer(), days))
        if (clear) put("action", "clear")
    }, account)

suspend fun AIOBooksClient.removeActivity(item: String, device: String, account: String): ActivityReply =
    post("/stats", buildJsonObject {
        put("action", "remove")
        put("item", item)
        put("device", device)
        put("days", buildJsonObject {})
    }, account)
