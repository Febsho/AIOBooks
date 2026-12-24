package me.febsho.aiobooks.kit

import kotlinx.serialization.Serializable

@Serializable
data class Coverage(val ranges: List<Span> = emptyList()) {
    @Serializable
    data class Span(val start: Double, val end: Double)

    val length get() = ranges.sumOf { it.end - it.start }
    val fraction get() = length.coerceIn(0.0, 1.0)

    fun add(start: Double, end: Double): Coverage {
        if (!start.isFinite() || !end.isFinite() || end <= start) return this
        val range = Span(maxOf(0.0, start), maxOf(0.0, end))
        val remaining = mutableListOf<Span>()
        val ordered = ranges + range
        for (span in ordered.sortedBy { it.start }) {
            if (remaining.isEmpty() || remaining.last().end < span.start) remaining.add(span)
            else {
                val last = remaining.removeAt(remaining.lastIndex)
                val joined = Span(last.start, maxOf(last.end, span.end))
                remaining.add(joined)
            }
        }
        return Coverage(remaining)
    }
}

fun Coverage.readerFinished(lastPage: Boolean, turned: Boolean, total: Int) =
    lastPage && turned && (total in 1..4 || fraction >= .60 - 1e-8)

fun Coverage.audioFinished(endedWhilePlaying: Boolean) = endedWhilePlaying && fraction >= .50 - 1e-8

fun audioInterval(previous: Double, position: Double, wallSeconds: Double, rate: Double): Coverage.Span? {
    val distance = position - previous
    return Coverage.Span(previous, position).takeIf {
        wallSeconds in 0.0..5.0 && distance > 0 && distance <= wallSeconds * rate + .45
    }
}

@Serializable
data class ReadingCoverage(val files: Map<Int, ReadingFile> = emptyMap()) {
    @Serializable
    data class ReadingFile(val pages: Int, val layout: String, val seen: Coverage = Coverage())

    fun see(file: Int, count: Int, layout: String, from: Int, through: Int): ReadingCoverage {
        if (file < 0 || count <= 0 || from !in 0 until count || through !in from until count) return this
        val chapter = files[file]?.takeIf { it.pages == count && it.layout == layout } ?: ReadingFile(count, layout)
        return copy(files = files + (file to chapter.copy(seen = chapter.seen.add(from.toDouble(), through + 1.0))))
    }

    fun finished(file: Int, totalFiles: Int, through: Int, turned: Boolean): Boolean {
        if (!turned || file != totalFiles - 1 || files.size != totalFiles ||
            files[file]?.pages != through + 1) return false
        val total = files.values.sumOf { it.pages.toLong() }
        val visited = files.values.sumOf { it.seen.length }
        return total in 1..4 || (total > 0 && visited >= total * .60)
    }
}

@Serializable
data class ListeningCoverage(val tracks: Map<Int, Coverage> = emptyMap(), val durations: Map<Int, Double> = emptyMap()) {
    fun track(file: Int, duration: Double): ListeningCoverage =
        if (file < 0 || !duration.isFinite() || duration <= 0 || durations[file] == duration) this
        else copy(durations = durations + (file to duration))

    fun hear(file: Int, span: Coverage.Span): ListeningCoverage {
        val duration = durations[file] ?: return this
        val coverage = tracks[file] ?: Coverage()
        return copy(tracks = tracks + (file to coverage.add(span.start.coerceIn(0.0, duration), span.end.coerceIn(0.0, duration))))
    }

    fun finished(fileCount: Int, naturalEnd: Boolean): Boolean {
        if (!naturalEnd || fileCount <= 0 || (0 until fileCount).any { it !in durations }) return false
        val total = (0 until fileCount).sumOf { durations.getValue(it) }
        return tracks.filterKeys { it in 0 until fileCount }.values.sumOf { it.length } >= total * .50
    }
}
