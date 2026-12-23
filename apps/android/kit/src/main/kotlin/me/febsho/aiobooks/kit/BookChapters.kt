package me.febsho.aiobooks.kit

import java.text.Normalizer
import kotlin.math.abs
import kotlinx.serialization.*

internal val String.byteCount get() = encodeToByteArray().size
private val separators = Regex("""[^\p{L}\p{N}]+""")
private val marks = Regex("""\p{M}+""")
internal fun words(text: String): List<String> =
    Normalizer.normalize(text, Normalizer.Form.NFKD).lowercase().replace("ß", "ss")
        .replace(marks, "").split(separators).filter { it.isNotEmpty() }

object BookChapters {
    const val byteLimit = 1_048_576
    const val limit = 2000

    fun valid(cuts: List<AudioChapter>, duration: Double): Boolean {
        if (cuts.size > limit || duration.finite() <= 0) return false
        var previous = -1.0
        for (cut in cuts) {
            if (!(cut.start >= 0 && cut.start > previous && cut.start < duration) || cut.title.byteCount > 512) return false
            previous = cut.start
        }
        return true
    }

    fun mediaTrack(track: AudioTrack) =
        if (track.chapters.singleOrNull()?.start == 0.0) AudioTrack(track.duration) else track

    fun embedded(tracks: List<AudioTrack>): List<AudioChapter>? {
        var offset = 0.0
        val result = mutableListOf<AudioChapter>()
        var count = 0
        for (track in tracks) {
            if (!valid(track.chapters, track.duration)) return null
            count += track.chapters.size
            if (track.chapters.firstOrNull()?.start != 0.0) result += AudioChapter(offset)
            track.chapters.mapTo(result) { AudioChapter(offset + it.start, it.title) }
            if (result.size > limit) return null
            offset += track.duration
        }
        return result.takeIf { count > 1 }
    }

    private fun normalized(text: String) = words(text).joinToString("")
    fun searchable(title: String, author: String) =
        listOf(title, author).all { it.byteCount <= 512 && normalized(it).isNotEmpty() }

    fun languageCode(value: String?) = when (value?.lowercase()?.split('-', '_')?.firstOrNull { it.isNotEmpty() }) {
        "de", "deu", "ger", "german", "deutsch" -> "de"
        "en", "eng", "english" -> "en"
        else -> null
    }

    fun mainTitle(title: String) = title
        .replace(Regex("""(?i)\[[^\]]*]|\([^)]*\)|\b(?:unabridged|ungekürzt)\b"""), "")
        .replace(Regex("""(?i)(?:\s+[-–—]\s+|:\s+|,?\s+(?:band|teil|book|vol\.?)\s+\d+\b).*"""), "")
        .replace(Regex("""^[\s\p{P}]+|[\s\p{P}]+$"""), "")

    fun tolerance(duration: Double) = maxOf(180.0, duration * 0.02)

    enum class Store(val region: String) {
        de("de"), com("us");
        val rawValue get() = name
    }
    data class Edition(
        val asin: String, val title: String, val subtitle: String, val language: String, val authors: List<String>,
        val narrator: String, val duration: Double, val store: Store
    ) { val id get() = store.region + asin }

    @Serializable private data class Author(val name: String)
    @Serializable private data class Product(
        val asin: String?, val title: String?, val subtitle: String?, val language: String?,
        val authors: List<Author>?, val narrators: List<Author>?,
        @SerialName("runtime_length_min") val minutes: Double?
    )
    @Serializable private data class Catalog(val products: List<Product>)

    fun editions(data: ByteArray, store: Store): List<Edition> {
        if (data.size > byteLimit) return emptyList()
        val products = kitJson.decodeFromString<Catalog>(data.decodeToString()).products
        if (products.size > 10) return emptyList()
        return products.mapNotNull { p ->
            val authors = p.authors.orEmpty()
            val narrators = p.narrators.orEmpty()
            val id = p.asin ?: return@mapNotNull null
            val minutes = p.minutes ?: return@mapNotNull null
            val title = p.title ?: return@mapNotNull null
            if (!id.matches(Regex("[0-9A-Z]{10}")) || minutes <= 0 || minutes > 1_000_000 ||
                title.byteCount > 512 || normalized(title).isEmpty() || p.subtitle.orEmpty().byteCount > 512 ||
                p.language.orEmpty().byteCount > 64 || authors.size > 20 || narrators.size > 20 ||
                (authors + narrators).any { it.name.byteCount > 512 || normalized(it.name).isEmpty() }) return@mapNotNull null
            Edition(id, title, p.subtitle.orEmpty(), p.language.orEmpty(),
                authors.map { it.name }.filterNot { " — " in it }, narrators.joinToString(", ") { it.name }, minutes * 60, store)
        }
    }

    fun matches(editions: List<Edition>, title: String, author: String, duration: Double, language: String? = null): List<Edition> {
        if (!searchable(title, author) || duration.finite() <= 0) return emptyList()
        val name = normalized(mainTitle(title))
        val names = words(author).toSet()
        val local = languageCode(language)
        return editions.filter { edition ->
            (local == null || edition.language.isEmpty() || languageCode(edition.language) == local) &&
                name.isNotEmpty() && normalized(mainTitle(edition.title)) == name &&
                abs(edition.duration - duration) <= tolerance(duration) &&
                edition.authors.any { names.containsAll(words(it)) }
        }.sortedBy { abs(it.duration - duration) }
    }

    fun candidates(data: ByteArray, title: String, author: String, duration: Double, language: String? = null) =
        matches(editions(data, Store.com), title, author, duration, language).map { it.asin }

    @Serializable private data class Entry(val title: String, val startOffsetMs: Double, val lengthMs: Double)
    @Serializable private data class Response(
        val asin: String?, val region: String?, val chapters: List<Entry>,
        val runtimeLengthMs: Double, val brandIntroDurationMs: Double?
    )
    data class Parsed(val cuts: List<AudioChapter>, val difference: Double)

    fun parse(data: ByteArray, duration: Double, edition: Edition? = null, manual: Boolean = false): Parsed? {
        if (data.size > byteLimit || duration.finite() <= 0) return null
        val response = kitJson.decodeFromString<Response>(data.decodeToString())
        if (edition != null && (response.asin != edition.asin || response.region != edition.store.region)) return null
        val runtime = response.runtimeLengthMs / 1000
        val intro = (response.brandIntroDurationMs ?: 0.0) / 1000
        val tolerance = tolerance(duration)
        val difference = abs(runtime - duration)
        val shifted = difference > tolerance
        if (runtime <= 0 || !manual && shifted || intro < 0 || intro > tolerance || intro >= runtime ||
            response.chapters.size !in 2..limit) return null
        var end = 0.0
        for (entry in response.chapters) {
            val start = entry.startOffsetMs / 1000
            if (entry.title.byteCount > 512 || start < 0 || start >= runtime || start < end - 0.001 || entry.lengthMs <= 0) return null
            end = start + entry.lengthMs / 1000
        }
        if (abs(runtime - end) > tolerance || end > runtime + 0.001) return null
        val shift = if (response.chapters.first().startOffsetMs == 0.0 && end + intro <= runtime + 0.001) intro else 0.0
        val cuts = response.chapters.map {
            val start = it.startOffsetMs / 1000
            AudioChapter(if (shifted) start else (start + shift) * duration / runtime, it.title)
        }
        if (!valid(cuts, if (shifted) runtime else duration)) return null
        val retained = cuts.filter { it.start < duration }
        return if (retained.size > 1) Parsed(retained, difference) else null
    }
}
