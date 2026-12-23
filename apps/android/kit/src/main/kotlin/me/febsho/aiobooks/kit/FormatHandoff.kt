package me.febsho.aiobooks.kit

import kotlin.math.abs
import kotlinx.coroutines.*

object FormatHandoff {
    fun uniqueItem(title: String, author: String, kind: BookKind, library: List<LibraryItem>): LibraryItem? {
        val name = words(title)
        val writer = words(author)
        if (name.isEmpty() || writer.isEmpty() || writer.joinToString(" ") in
            listOf("unknown", "unknown author", "various artists")) return null
        return library.singleOrNull { it.kind == kind && words(it.title) == name && words(it.author) == writer }
    }
    fun counterpart(item: LibraryItem, library: List<LibraryItem>): LibraryItem? {
        val other = when (item.kind) {
            BookKind.audio -> BookKind.ebook
            BookKind.ebook -> BookKind.audio
            else -> return null
        }
        return uniqueItem(item.title, item.author, other, library)?.takeIf { it.id != item.id }
    }
    data class Hit(val page: Int, val seconds: Double, val pageFraction: Double) {
        fun correction(to: Int, secondsPerPage: Double) = (to - page + 0.1 - pageFraction) * secondsPerPage
    }
    private data class Span(val score: Int = 0, val matches: Int = 0, val first: Int = 0,
                            val last: Int = 0, val start: Int = 0, val end: Int = 0)
    private data class Candidate(val hit: Hit, val score: Int, val distance: Double)

    suspend fun locate(speech: List<Pair<String, Double>>, at: Double, pages: Map<Int, String>): Hit? =
        withContext(Dispatchers.Default) {
            val tokens = speech.flatMap { (text, seconds) -> words(text).map { it to seconds } }
            if (tokens.size < 8) return@withContext null
            val candidates = mutableListOf<Candidate>()
            val zero = Span()
            for ((page, text) in pages) {
                val printed = words(text)
                val row = Array(tokens.size + 1) { zero }
                var best = zero
                for ((i, word) in printed.withIndex()) {
                    ensureActive()
                    var diagonal = zero
                    for (j in tokens.indices) {
                        val above = row[j + 1]
                        var next = diagonal
                        diagonal = above
                        if (word == tokens[j].first) {
                            next = Span(next.score + 2, next.matches + 1, if (next.score == 0) j else next.first,
                                j, if (next.score == 0) i else next.start, i)
                        } else {
                            if (above.score > next.score) next = above
                            if (row[j].score > next.score) next = row[j]
                            next = if (next.score <= 2) zero else next.copy(score = next.score - 2)
                        }
                        row[j + 1] = next
                        if (next.score > best.score) best = next
                    }
                }
                if (best.matches < 8 || best.score < 12 ||
                    best.matches * 3 < 2 * maxOf(best.last - best.first + 1, best.end - best.start + 1) ||
                    tokens.subList(best.first, best.last + 1).map { it.first }.toSet().size < 6) continue
                val begin = tokens[best.first].second
                val finish = tokens[best.last].second
                val anchor = minOf(finish, maxOf(begin, at))
                val ratio = (anchor - begin) / maxOf(0.01, finish - begin)
                val offset = best.start + ratio * (best.end - best.start)
                candidates += Candidate(Hit(page, begin, offset / printed.size), best.score, abs(anchor - at))
            }
            val distance = candidates.minOfOrNull { it.distance } ?: return@withContext null
            if (distance > 5) return@withContext null
            val nearby = candidates.filter { it.distance <= distance + 1 }.sortedByDescending { it.score }
            if (nearby.size > 1 && nearby[1].score * 5 >= nearby[0].score * 4) null else nearby.firstOrNull()?.hit
        }
}
