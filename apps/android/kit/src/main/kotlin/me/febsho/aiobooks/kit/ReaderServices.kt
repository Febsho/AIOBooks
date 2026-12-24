package me.febsho.aiobooks.kit

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.*
import kotlin.math.roundToInt

fun readerOptions(width: Double, height: Double, density: Double, paired: Boolean,
                  textLayout: Boolean, font: Int, size: String): ReaderOptions {
    val pageWidth = width / if (paired) 2 else 1
    val column = maxOf(280.0, minOf(pageWidth, maxOf(340.0, height * .7))).roundToInt()
    val shown = when {
        textLayout -> column.toDouble()
        size == "Fit page" -> minOf(pageWidth, height * .8)
        size == "Enlarge" -> pageWidth * 1.65
        else -> pageWidth
    }
    return ReaderOptions(width = (shown * minOf(3.0, density)).coerceIn(800.0, 2800.0).roundToInt(),
        layout = if (textLayout) "${minOf(900, column)}x${height.coerceIn(400.0, 1400.0).roundToInt()}x$font" else null)
}

@Serializable
data class SearchHit(val page: Int, val before: String, val match: String, val after: String)

@Serializable
data class ReaderSearch(val hits: List<SearchHit>, val more: Boolean = false)

@Serializable
data class ReaderChapter(val page: Int, val title: String, val level: Int = 0)

@Serializable
data class ReaderChapters(val chapters: List<ReaderChapter>)

@Serializable
data class TranslatedPage(val count: Int, val image: String, val text: String, val source: String, val translated: Boolean) {
    fun page() = ReaderPage(count, image, text)
}

sealed interface TranslationReply {
    data class Preparing(val progress: Double) : TranslationReply
    data class Ready(val page: TranslatedPage) : TranslationReply
}

@Serializable
private data class PreparingResponse(val preparing: Double)

@Serializable
data class AuthorCatalog(val name: String, val books: List<Book>, val about: AuthorAbout? = null)

@Serializable
data class AuthorAbout(val image: String? = null, val description: String? = null, val url: String? = null)

val Book.releaseDate get() = catalogFields["released"]?.let { (it as? JsonPrimitive)?.contentOrNull }.orEmpty()
val Book.authorSeries get() = catalogFields["series"]?.let { (it as? JsonPrimitive)?.contentOrNull }.orEmpty()
val Book.seriesNumber get() = catalogFields["number"]?.let { (it as? JsonPrimitive)?.doubleOrNull }
val Book.authorVotes get() = catalogFields["votes"]?.let { (it as? JsonPrimitive)?.intOrNull } ?: 0

suspend fun AIOBooksClient.author(name: String, language: String? = null, kind: BookKind? = null): AuthorCatalog =
    post("/author", fields("name" to name, "lang" to language?.takeIf { it.isNotBlank() }, "kind" to kind))

suspend fun AIOBooksClient.readerSearch(item: String, file: Int, query: String, layout: String?): ReaderSearch =
    decode(resource(endpoint("reader", item, file.toString(), "search",
        query = listOfNotNull("q" to query, layout?.let { "layout" to it }))).data)

suspend fun AIOBooksClient.readerContents(item: String, file: Int, layout: String?): ReaderChapters =
    decode(resource(endpoint("reader", item, file.toString(), "contents",
        query = listOfNotNull(layout?.let { "layout" to it }))).data)

suspend fun AIOBooksClient.translatedPage(item: String, file: Int, page: Int, target: String,
                                          options: ReaderOptions): TranslationReply {
    val response = resource(endpoint("reader", item, file.toString(), page.toString(), "translated",
        query = listOf("lang" to target) + options.query(true)))
    return if (response.response.code == 202)
        TranslationReply.Preparing(decode<PreparingResponse>(response.data).preparing.coerceIn(0.0, 1.0))
    else TranslationReply.Ready(decode(response.data))
}

fun pageSearch(text: String, query: String, page: Int): List<SearchHit> {
    val clean = text.replace(Regex("\\s+"), " ")
    val needle = query.trim().replace(Regex("\\s+"), " ")
    if (needle.length < 2) return emptyList()
    return Regex(Regex.escape(needle), RegexOption.IGNORE_CASE).findAll(clean).map {
        val start = it.range.first
        val end = it.range.last + 1
        SearchHit(page, clean.substring(maxOf(0, start - 65), start), it.value,
            clean.substring(end, minOf(clean.length, end + 65)))
    }.take(100).toList()
}

fun readerUsesTextLayout(extension: String) = extension.trim('.').lowercase() in setOf("epub", "mobi", "fb2")

fun readerSpreads(count: Int, layout: String): List<Int> = when (layout) {
    "Double" -> (0 until count step 2).toList()
    "Cover + pairs" -> if (count <= 0) emptyList() else listOf(0) + (1 until count step 2).toList()
    else -> (0 until count).toList()
}
