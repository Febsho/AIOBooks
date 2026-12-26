package me.febsho.aiobooks.kit

import kotlinx.serialization.Serializable

@Serializable
data class MangaChapter(
    val id: String,
    val title: String,
    val author: String = "",
    val number: String? = null,
    val volume: String? = null,
    val label: String = "",
    /** A folder the reader made, not a series of a catalog. */
    val custom: Boolean = false,
    /** A series of books, comics or audiobooks grouped from metadata. */
    val auto: Boolean = false,
)

@Serializable
data class MangaSeries(
    val id: String,
    val title: String,
    val author: String = "",
    val cover: String = "",
    val chapters: List<String> = emptyList(),
    val custom: Boolean = false,
    val auto: Boolean = false,
    val kind: String = "",
)

val MangaSeries.titles: Boolean get() = custom || auto

@Serializable
data class MangaSeriesResponse(
    val series: MangaSeriesDetail? = null,
    val gaps: List<String> = emptyList(),
)

@Serializable
data class MangaSeriesDetail(val chapters: List<LibraryItem> = emptyList())

@Serializable
data class MissingChapter(val book: Book, val number: String)

@Serializable
data class DeletedChapters(val deleted: List<String> = emptyList(), val failed: Map<String, String> = emptyMap())

@Serializable
data class SeriesTrackerMatch(val match: TrackerMatch? = null, val connected: Boolean = false)

fun mangaFolders(items: List<LibraryItem>, folders: List<MangaSeries> = emptyList()): List<MangaSeries> {
    val grouped = items.filter { it.chapter != null }.groupBy { it.chapter!!.id }
    val known = folders.associateBy { it.id }
    val owned = items.mapTo(hashSetOf()) { it.id }
    return (known.keys + grouped.keys).mapNotNull { id ->
        val summary = known[id]
        val chapters = orderedChapters(grouped[id].orEmpty()).map { it.id }
        val visible = (summary?.chapters.orEmpty().filter { it in owned } + chapters).distinct()
        if (visible.isEmpty()) return@mapNotNull null
        if (summary != null) {
            val kind = summary.kind.ifEmpty { grouped[id].orEmpty().firstOrNull()?.kind?.rawValue.orEmpty() }
            summary.copy(chapters = visible, kind = kind)
        } else {
            val chapter = grouped.getValue(id).first().chapter!!
            MangaSeries(id, chapter.title, chapter.author, endpoint("library", "series", id, "cover"), visible,
                chapter.custom, chapter.auto, grouped.getValue(id).first().kind.rawValue)
        }
    }
}

fun orderedChapters(items: List<LibraryItem>): List<LibraryItem> = items.sortedWith(
    compareBy<LibraryItem, java.math.BigDecimal?>(nullsLast()) { it.chapter?.number?.toBigDecimalOrNull() }
        .thenBy(nullsLast()) { it.chapter?.volume?.toBigDecimalOrNull() }
        .thenBy { it.title }
)

private val chapterNumberPattern = Regex("""[0-9]{1,6}(?:\.[0-9]{1,3})?""")
private fun String.chapterNumber() =
    takeIf(chapterNumberPattern::matches)?.toBigDecimalOrNull()?.stripTrailingZeros()

fun mangaGaps(items: List<LibraryItem>, known: List<String> = emptyList()): List<String> {
    val owned = items.mapNotNull { it.chapter?.number?.chapterNumber() }.toSet()
    val end = owned.filter { it.scale() <= 0 && it in 1.toBigDecimal()..5000.toBigDecimal() }
        .maxOrNull()?.toInt() ?: 0
    return (known.mapNotNull { it.chapterNumber() } + (1..end).map { it.toBigDecimal().stripTrailingZeros() })
        .distinct().filterNot { it in owned }.sorted().map { it.toPlainString() }
}

fun Position?.chapterRead(): Boolean = this != null && reset != true && done >= 1.0

fun continueChapter(items: List<LibraryItem>, position: (LibraryItem) -> Position?): LibraryItem? =
    orderedChapters(items).filterNot { position(it).chapterRead() }.maxByOrNull {
        position(it)?.takeUnless { mark -> mark.reset == true }?.at ?: 0
    }

suspend fun AIOBooksClient.mangaSeries(id: String): MangaSeriesResponse =
    post(endpoint("library", "series", id))

suspend fun AIOBooksClient.seriesGaps(id: String): MangaSeriesResponse =
    post(endpoint("library", "series", id), fields("action" to "gaps"))

suspend fun AIOBooksClient.findChapter(id: String, number: String): MissingChapter =
    post(endpoint("library", "series", id), fields("action" to "find-chapter", "number" to number))

suspend fun AIOBooksClient.deleteReadChapters(id: String): DeletedChapters =
    post(endpoint("library", "series", id), fields("action" to "delete-read"))

suspend fun AIOBooksClient.setChapterCover(id: String, file: Int? = null, page: Int? = null): Success =
    post(endpoint("library", id, "chapter-cover"), fields(
        "action" to if (page == null) "reset" else "save", "file" to file, "page" to page))

suspend fun AIOBooksClient.seriesMatch(id: String): SeriesTrackerMatch =
    post("/tracking", fields("action" to "match", "service" to "anilist", "item" to id))

@Serializable
data class OwnFolders(val folders: List<String> = emptyList(), val items: Map<String, String> = emptyMap())

@Serializable
private class SeriesBook(val book: Book)

/** An empty [name] takes the titles out of their folder. */
suspend fun AIOBooksClient.place(items: List<String>, name: String): OwnFolders =
    post("/folders", kotlinx.serialization.json.buildJsonObject {
        put("action", kotlinx.serialization.json.JsonPrimitive("place"))
        put("items", kotlinx.serialization.json.JsonArray(items.map { kotlinx.serialization.json.JsonPrimitive(it) }))
        put("name", kotlinx.serialization.json.JsonPrimitive(name))
    })

suspend fun AIOBooksClient.orderFolder(id: String, items: List<String>): OwnFolders =
    post("/folders", kotlinx.serialization.json.buildJsonObject {
        put("action", kotlinx.serialization.json.JsonPrimitive("order"))
        put("series", kotlinx.serialization.json.JsonPrimitive(id))
        put("items", kotlinx.serialization.json.JsonArray(items.map { kotlinx.serialization.json.JsonPrimitive(it) }))
    })

suspend fun AIOBooksClient.seriesDetails(id: String): Book =
    post<SeriesBook>(endpoint("library", "series", id), fields("action" to "details")).book
