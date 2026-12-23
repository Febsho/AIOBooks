package me.febsho.aiobooks.feature.library

import java.io.File
import java.net.URLEncoder
import java.security.MessageDigest
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.*
import kotlinx.serialization.Serializable
import me.febsho.aiobooks.core.*
import me.febsho.aiobooks.kit.*
import okhttp3.OkHttpClient
import okhttp3.Request

@Serializable
data class ChapterCache(val cuts: List<AudioChapter>, val source: String, val manual: Boolean)

/** Official chapter names from Audible (search) and Audnex (chapters), matched by title, author and length. */
object ChapterLookup {
    const val preference = "aio.onlineChapters"
    private val http = OkHttpClient.Builder().callTimeout(10, TimeUnit.SECONDS).build()

    fun enabled(model: AppModel) = !model.offline && (model.theme.prefs.onlineChapters ?: model.app.storage.getBoolean(preference, true))

    fun file(model: AppModel, item: LibraryItem, duration: Double): File {
        val identity = listOf(model.accountID, item.id, item.title, item.author, item.language.orEmpty(), duration.toString())
            .joinToString("\u0000")
        val key = MessageDigest.getInstance("SHA-256").digest(identity.encodeToByteArray()).joinToString("") { "%02x".format(it) }
        return File(File(model.directory, "chapters").apply { mkdirs() }, key)
    }

    fun read(file: File): ChapterCache? = runCatching { kitJson.decodeFromString(ChapterCache.serializer(), file.readText()) }.getOrNull()
    fun save(file: File, cache: ChapterCache) = file.writeText(kitJson.encodeToString(ChapterCache.serializer(), cache))

    private suspend fun fetch(url: String): ByteArray = withContext(Dispatchers.IO) {
        http.newCall(Request.Builder().url(url).build()).execute().use { response ->
            check(response.code == 200) { "Chapter service unavailable." }
            val source = response.body.source()
            check(!source.request(BookChapters.byteLimit + 1L)) { "Chapter response too large." }
            source.buffer.readByteArray()
        }
    }

    suspend fun search(query: String, store: BookChapters.Store, author: String? = null): List<BookChapters.Edition> {
        if (query.isBlank() || query.length > 512) return emptyList()
        fun enc(value: String) = URLEncoder.encode(value, "UTF-8")
        val terms = if (author == null) "keywords=${enc(query)}" else "title=${enc(query)}&author=${enc(author)}"
        return BookChapters.editions(fetch("https://api.audible.${store.rawValue}/1.0/catalog/products?$terms" +
            "&num_results=10&response_groups=product_desc,product_attrs,contributors"), store)
    }

    suspend fun chapters(edition: BookChapters.Edition, duration: Double, manual: Boolean): Pair<ChapterCache, Double> {
        val data = fetch("https://api.audnex.us/books/${edition.asin}/chapters?region=${edition.store.region}")
        val result = BookChapters.parse(data, duration, edition, manual) ?: error("These chapters don’t fit this audiobook.")
        val label = listOf(edition.title, edition.narrator).filter { it.isNotEmpty() }.joinToString(", ")
        val warning = if (result.difference > BookChapters.tolerance(duration)) "\nChapters may be shifted." else ""
        return ChapterCache(result.cuts, "Official chapters · $label$warning", manual) to result.difference
    }

    suspend fun online(item: LibraryItem, duration: Double): ChapterCache? {
        if (!BookChapters.searchable(item.title, item.author)) return null
        val name = BookChapters.mainTitle(item.title)
        val stores = BookChapters.Store.entries.let { if (BookChapters.languageCode(item.language) == "de") it else it.reversed() }
        var best: Pair<ChapterCache, Double>? = null
        val seen = mutableSetOf<String>()
        for (store in stores) for (keywords in listOf(false, true)) {
            val results = attempt { search(if (keywords) "$name ${item.author}" else name, store, item.author.takeUnless { keywords }) } ?: continue
            val matches = BookChapters.matches(results, item.title, item.author, duration, item.language)
            for (edition in matches) {
                if (!seen.add(edition.id)) continue
                val result = attempt { chapters(edition, duration, false) } ?: continue
                if (result.second < (best?.second ?: Double.MAX_VALUE)) best = result
                if (result.second == 0.0) return result.first
            }
            if (matches.isNotEmpty()) break
        }
        return best?.first
    }

    private suspend fun <T> attempt(block: suspend () -> T): T? =
        try { block() } catch (e: CancellationException) { throw e } catch (e: Exception) { null }
}
