package me.febsho.aiobooks.kit

import java.time.Instant
import kotlin.math.ceil
import kotlinx.serialization.Serializable

internal fun Double.finite() = if (isFinite()) this else 0.0
internal fun Double.fraction() = finite().coerceIn(0.0, 1.0)

data class PlaybackLocation(val file: Int, val seconds: Double)

class PlaybackTimeline private constructor(val offsets: List<Double>, val duration: Double, val chapters: List<Chapter>) {
    data class Chapter(val title: String, val location: PlaybackLocation, val start: Double, val duration: Double)

    companion object {
        operator fun invoke(tracks: List<AudioTrack?>): PlaybackTimeline? {
            if (tracks.isEmpty()) return null
            val offsets = mutableListOf<Double>()
            val starts = mutableListOf<Chapter>()
            var length = 0.0
            for ((file, track) in tracks.withIndex()) {
                if (track == null || track.duration.finite() <= 0) return null
                offsets += length
                val cuts = track.chapters.filter { it.start >= 0 && it.start < track.duration }.sortedBy { it.start }
                for (cut in withZero(cuts)) {
                    val start = length + cut.start
                    if (starts.lastOrNull()?.start == start) continue
                    starts += Chapter(cut.title, PlaybackLocation(file, cut.start), start, 0.0)
                }
                length += track.duration
                if (!length.isFinite()) return null
            }
            return PlaybackTimeline(offsets, length, starts.mapIndexed { i, cut ->
                cut.copy(duration = (starts.getOrNull(i + 1)?.start ?: length) - cut.start)
            })
        }
        private fun withZero(cuts: List<AudioChapter>) =
            if (cuts.firstOrNull()?.start == 0.0) cuts else listOf(AudioChapter()) + cuts
    }

    fun replacingChapters(cuts: List<AudioChapter>): PlaybackTimeline? {
        if (cuts.size < 2 || !BookChapters.valid(cuts, duration)) return null
        val starts = withZero(cuts)
        return PlaybackTimeline(offsets, duration, starts.mapIndexed { i, cut ->
            Chapter(cut.title, location(cut.start), cut.start, (starts.getOrNull(i + 1)?.start ?: duration) - cut.start)
        })
    }

    fun location(seconds: Double): PlaybackLocation {
        val time = seconds.finite().coerceIn(0.0, maxOf(0.0, duration - 0.01))
        val file = offsets.indexOfLast { it <= time }
        return PlaybackLocation(file, time - offsets[file])
    }

    fun elapsed(location: PlaybackLocation): Double {
        val start = offsets.getOrNull(location.file) ?: return 0.0
        val end = offsets.getOrNull(location.file + 1) ?: duration
        return start + location.seconds.finite().coerceIn(0.0, end - start)
    }

    fun chapterIndex(location: PlaybackLocation): Int {
        val time = elapsed(location)
        return chapters.indexOfLast { it.start <= time }.coerceAtLeast(0)
    }

    fun chapterTitle(index: Int, bookTitle: String): String? {
        val title = chapters.getOrNull(index)?.title ?: return null
        val name = title.replace(Regex("""(?i)\.[a-z0-9]{2,4}$"""), "").replace('_', ' ')
            .replace(Regex("""(?i)^(?:(?:chapter|part|track|kapitel|disc)\s*)?\d+[\s.:-]*"""), "").trim()
        val prefix = "Chapter ${index + 1}"
        return if (name.isEmpty() || name.length > 55 || name.equals(bookTitle, true)) prefix else "$prefix · $name"
    }
}

class PlayerState(fileCount: Int, tracks: List<AudioTrack?> = emptyList()) {
    sealed interface SleepTimer {
        object off : SleepTimer
        data class deadline(val date: Instant) : SleepTimer
        object endOfTrack : SleepTimer
    }
    sealed interface TrackEnd {
        object pause : TrackEnd
        data class advance(val location: PlaybackLocation) : TrackEnd
        object finished : TrackEnd
    }
    companion object { val speeds = listOf(0.65, 0.8, 1.0, 1.15, 1.25, 1.5, 1.75, 2.0, 2.5) }
    val fileCount = maxOf(0, fileCount)
    var timeline = if (fileCount == tracks.size) PlaybackTimeline(tracks) else null
        private set
    private var currentSpeed = 1.0
    val speed get() = currentSpeed
    private var timer: SleepTimer = SleepTimer.off
    val sleepTimer get() = timer
    fun setChapters(cuts: List<AudioChapter>) { timeline?.replacingChapters(cuts)?.let { timeline = it } }
    fun setSpeed(speed: Double) { if (speed in speeds) currentSpeed = speed }
    fun setSleepTimer(timer: SleepTimer) { this.timer = timer }
    fun timerExpired(at: Instant = Instant.now()): Boolean {
        val deadline = timer as? SleepTimer.deadline ?: return false
        if (at < deadline.date) return false
        timer = SleepTimer.off
        return true
    }
    fun trackEnded(file: Int, at: Instant = Instant.now()): TrackEnd {
        if (timer == SleepTimer.endOfTrack || timerExpired(at)) {
            timer = SleepTimer.off
            return TrackEnd.pause
        }
        return if (file in 0 until fileCount - 1) TrackEnd.advance(PlaybackLocation(file + 1, 0.0)) else TrackEnd.finished
    }
    fun seek(from: PlaybackLocation, by: Double, trackDuration: Double): PlaybackLocation {
        timeline?.let { return it.location(it.elapsed(from) + by.finite()) }
        return from.copy(seconds = (from.seconds + by.finite()).coerceIn(0.0, maxOf(0.0, trackDuration.finite())))
    }
    fun section(index: Int, trackDuration: Double = 0.0): PlaybackTimeline.Chapter? {
        timeline?.let { return it.chapters.getOrNull(index) }
        if (index !in 0 until fileCount) return null
        return PlaybackTimeline.Chapter("Part ${index + 1}", PlaybackLocation(index, 0.0), 0.0, maxOf(0.0, trackDuration.finite()))
    }
    fun scrub(section: Int, seconds: Double, trackDuration: Double = 0.0): PlaybackLocation? {
        val cut = section(section, trackDuration) ?: return null
        val offset = seconds.coerceIn(0.0, maxOf(0.0, cut.duration - 0.3))
        return timeline?.location(cut.start + offset) ?: cut.location.copy(seconds = cut.location.seconds + offset)
    }
    fun progress(at: PlaybackLocation, trackDuration: Double): Position {
        val seconds = maxOf(0.0, at.seconds.finite())
        timeline?.let {
            val elapsed = it.elapsed(at)
            return Position(done = elapsed / it.duration, file = at.file, value = seconds, left = it.duration - elapsed)
        }
        val duration = trackDuration.finite().takeIf { it > 0 } ?: 1.0
        val done = if (fileCount > 0) (at.file + seconds / duration) / fileCount else 0.0
        return Position(done = done.coerceIn(0.0, 1.0), file = at.file, value = seconds)
    }
    fun resume(mark: Position?): PlaybackLocation {
        if (mark == null || mark.reset == true || fileCount == 0) return PlaybackLocation(0, 0.0)
        if (mark.value != null && mark.value.isFinite() && mark.file in 0 until fileCount)
            return PlaybackLocation(mark.file, maxOf(0.0, mark.value))
        val fraction = mark.done.fraction()
        timeline?.let { return it.location(it.duration * fraction) }
        return PlaybackLocation(maxOf(0, ceil(fraction * fileCount).toInt() - 1), 0.0)
    }
}

@Serializable
class SleepRecovery private constructor(private val start: Position, private val stop: Position, val automatic: Boolean?) {
    constructor(start: PlaybackLocation, stop: PlaybackLocation, automatic: Boolean = false) : this(
        Position(file = start.file, value = start.seconds), Position(file = stop.file, value = stop.seconds),
        automatic.takeIf { it })
    fun target(player: PlayerState, minutesBack: Int? = null): PlaybackLocation {
        if (minutesBack == null) return player.resume(start)
        val end = player.resume(stop)
        return player.seek(end, -maxOf(0, minutesBack) * 60.0, end.seconds)
    }
}

/** The automatic countdown is available only in the overnight listening window. */
fun defaultSleepMinutes(preference: String?, localHour: Int): Int? =
    preference?.toIntOrNull()?.takeIf { minutes ->
        (localHour in 22..23 || localHour in 0..4) && minutes in listOf(15, 30, 45, 60)
    }
