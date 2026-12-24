package me.febsho.aiobooks.kit

import java.time.*
import kotlin.math.*
import kotlin.time.Duration.Companion.seconds
import kotlinx.serialization.*
import kotlinx.serialization.encoding.*

private typealias Days = Map<String, Map<String, ActivityHistory.Entry>>
private val LocalDate.key get() = "$year-$monthValue-$dayOfMonth"
private val LocalDate.weekday get() = dayOfWeek.value - 1

@Serializable(with = ActivityHistory.Codec::class)
class ActivityHistory(days: Days = emptyMap()) {
    var days = days
        private set

    object Codec : KSerializer<ActivityHistory> {
        private val map = kotlinx.serialization.serializer<Days>()
        override val descriptor = map.descriptor
        override fun serialize(encoder: Encoder, value: ActivityHistory) = map.serialize(encoder, value.days)
        override fun deserialize(decoder: Decoder) = ActivityHistory(map.deserialize(decoder))
    }

    @Serializable
    data class Entry(val seconds: Double, val pages: Int, val kind: BookKind, val title: String,
                     val at: Long, val hours: Map<String, Double>? = null)

    fun record(item: LibraryItem, seconds: Double = 0.0, pages: Int = 0, at: Instant = Instant.now(),
               calendar: ZoneId = ZoneId.systemDefault()) {
        val date = at.atZone(calendar)
        val day = date.toLocalDate().key
        val entries = days[day].orEmpty()
        val entry = entries[item.id] ?: Entry(0.0, 0, item.kind, item.title, at.toEpochMilli())
        val elapsed = maxOf(0.0, seconds.finite())
        val hour = date.hour.toString()
        val hours = if (elapsed > 0) entry.hours.orEmpty() + (hour to ((entry.hours?.get(hour) ?: 0.0) + elapsed))
            else entry.hours
        days = days + (day to (entries + (item.id to entry.copy(seconds = entry.seconds + elapsed,
            pages = entry.pages + maxOf(0, pages), at = at.toEpochMilli(), hours = hours))))
    }

    /** The newest entry, or 0. Everything recorded later has a higher value. */
    val latest: Long get() = days.values.flatMap { it.values }.maxOfOrNull { it.at } ?: 0

    /** What was recorded after [moment], split so that each part fits in one request. */
    fun changes(moment: Long, limit: Int = 100): List<ActivityHistory> = days.toSortedMap().flatMap { (day, rows) ->
        rows.filterValues { it.at > moment }.toSortedMap().toList().chunked(limit)
            .map { ActivityHistory(mapOf(day to it.toMap())) }
    }

    fun after(moment: Long) = ActivityHistory(days.mapValues { (_, rows) -> rows.filterValues { it.at > moment } }
        .filterValues { it.isNotEmpty() })

    /** Only what was read or heard in these formats; no format means all of them. */
    fun only(kinds: Set<BookKind>) = if (kinds.isEmpty()) this else ActivityHistory(days.mapValues { (_, rows) ->
        rows.filterValues { it.kind in kinds }
    }.filterValues { it.isNotEmpty() })

    fun without(title: String, moment: Long) = ActivityHistory(days.mapValues { (_, rows) ->
        rows.filterNot { (id, row) -> id == title && row.at <= moment }
    }.filterValues { it.isNotEmpty() })

    /** Adds what other devices recorded. */
    fun adding(other: ActivityHistory): ActivityHistory {
        val result = days.toMutableMap()
        for ((day, rows) in other.days) {
            val sum = result[day].orEmpty().toMutableMap()
            for ((id, row) in rows) {
                val own = sum[id]
                sum[id] = if (own == null) row else own.copy(seconds = own.seconds + row.seconds, pages = own.pages + row.pages,
                    at = maxOf(own.at, row.at), hours = (own.hours.orEmpty().keys + row.hours.orEmpty().keys).associateWith {
                        (own.hours?.get(it) ?: 0.0) + (row.hours?.get(it) ?: 0.0)
                    })
            }
            result[day] = sum
        }
        return ActivityHistory(result)
    }

    data class Row(val id: String, val entry: Entry)
    data class Day(val date: LocalDate, val rows: List<Row>) {
        val totals = Totals(
            rows.sumOf { if (it.entry.kind != BookKind.audio) it.entry.seconds else 0.0 },
            rows.sumOf { if (it.entry.kind == BookKind.audio) it.entry.seconds else 0.0 },
            rows.sumOf { it.entry.pages }, if (rows.isEmpty()) 0 else 1)
    }
    data class Totals(val reading: Double = 0.0, val listening: Double = 0.0, val pages: Int = 0, val activeDays: Int = 0) {
        val seconds get() = reading + listening
        val dailyAverage get() = if (activeDays > 0) seconds / activeDays else 0.0
        operator fun plus(other: Totals) = Totals(reading + other.reading, listening + other.listening,
            pages + other.pages, activeDays + other.activeDays)
    }
    data class Streak(val current: Int, val best: Int)
    data class TitleTotal(val id: String, val title: String, val kind: BookKind, val seconds: Double = 0.0, val pages: Int = 0)
    data class AuthorTotal(val author: String, val seconds: Double)
    data class Period(val start: LocalDate, val totals: Totals)
    data class HeatDay(val day: Day, val level: Int)
    data class Report(
        val days: List<Day>, val totals: Totals, val previous: Totals?, val streak: Streak, val longestDay: Day?,
        val periods: List<Period>, val secondsByKind: Map<BookKind, Double>, val libraryCountByKind: Map<BookKind, Int>,
        val secondsByWeekday: List<Double>, val secondsByHour: List<Double>, val titlesOpened: Int,
        val topTitles: List<TitleTotal>, val topAuthors: List<AuthorTotal>, val finishedTitles: Int, val heatmap: List<HeatDay>
    )
    enum class Range(val rawValue: Int) { week(7), month(30), year(365), all(0) }

    companion object {
        const val finishedThreshold = 0.95
        val goalMinutes = listOf(15, 30, 45, 60, 90, 120)
        const val defaultGoalMinutes = 30
        fun periodChangePercent(current: Double, previous: Double) =
            if (previous > 0) floor((current - previous) / previous * 100 + 0.5) else null
        fun goalFraction(seconds: Double, minutes: Int = defaultGoalMinutes) =
            minOf(1.0, maxOf(0.0, seconds) / (maxOf(1, minutes) * 60.0))
    }

    private fun sortedRows(entries: Map<String, Entry>) = entries.map { Row(it.key, it.value) }
        .sortedWith(compareByDescending<Row> { it.entry.at }.thenBy { it.id })

    fun history(calendar: ZoneId = ZoneId.systemDefault()) = days.values.mapNotNull {
        val rows = sortedRows(it)
        val newest = rows.firstOrNull() ?: return@mapNotNull null
        Day(Instant.ofEpochMilli(newest.entry.at).atZone(calendar).toLocalDate(), rows)
    }.sortedByDescending { it.date }

    private fun lastDays(length: Int, today: LocalDate, skip: Int = 0) = (length - 1 downTo 0).map {
        val date = today.minusDays(it.toLong() + skip)
        Day(date, sortedRows(days[date.key].orEmpty()))
    }
    private fun sum(days: List<Day>) = days.fold(Totals()) { total, day -> total + day.totals }

    private fun periods(days: List<Day>): List<Period> {
        val groups = mutableListOf<Period>()
        var previous: String? = null
        for (day in days) {
            val start = if (days.size in 32..92) day.date.minusDays(day.date.weekday.toLong()) else day.date
            val key = if (days.size > 92) YearMonth.from(start).toString() else start.key
            if (key != previous) groups += Period(start, day.totals)
            else groups[groups.lastIndex] = groups.last().copy(totals = groups.last().totals + day.totals)
            previous = key
        }
        return groups.takeLast(36)
    }

    fun streak(at: Instant = Instant.now(), calendar: ZoneId = ZoneId.systemDefault()): Streak {
        val active = lastDays(730, at.atZone(calendar).toLocalDate()).map { it.rows.isNotEmpty() }
        var run = 0
        var best = 0
        for (day in active) {
            run = if (day) run + 1 else 0
            best = maxOf(best, run)
        }
        return Streak((if (active.last()) active else active.dropLast(1)).takeLastWhile { it }.size, best)
    }

    fun report(range: Range = Range.month, library: List<LibraryItem> = emptyList(),
               positions: Map<String, Position> = emptyMap(), at: Instant = Instant.now(),
               calendar: ZoneId = ZoneId.systemDefault(), representativeIDs: Map<String, String> = emptyMap(),
               knownAuthors: Map<String, String> = emptyMap()): Report {
        val today = at.atZone(calendar).toLocalDate()
        val oldest = days.values.minOfOrNull { rows -> rows.values.minOfOrNull { it.at } ?: Long.MAX_VALUE }
        val age = oldest?.let { (at.toEpochMilli().toDouble() - it) / 86400000 } ?: 0.0
        val length = if (range == Range.all) (ceil(age) + 1).coerceIn(7.0, 3650.0).toInt() else range.rawValue
        val window = lastDays(length, today)
        val prior = if (range == Range.all) null else sum(lastDays(length, today, length))
        val longest = window.fold(window.last()) { best, day -> if (day.totals.seconds > best.totals.seconds) day else best }
        val byID = library.distinctBy { it.id }.associateBy { it.id }
        val perTitle = mutableMapOf<String, TitleTotal>()
        val byKind = mutableMapOf<BookKind, Double>()
        val weekdays = MutableList(7) { 0.0 }
        val hours = MutableList(24) { 0.0 }
        for (day in window) {
            weekdays[day.date.weekday] += day.totals.seconds
            for ((id, entry) in day.rows) {
                byKind[entry.kind] = (byKind[entry.kind] ?: 0.0) + entry.seconds
                for ((key, seconds) in entry.hours.orEmpty()) {
                    val hour = key.toIntOrNull() ?: continue
                    if (hour in hours.indices) hours[hour] += seconds
                }
                val representative = representativeIDs[id] ?: id
                val title = perTitle[representative] ?: TitleTotal(representative, byID[representative]?.title ?: entry.title, entry.kind)
                perTitle[representative] = title.copy(seconds = title.seconds + entry.seconds, pages = title.pages + entry.pages)
            }
        }
        val authors = mutableMapOf<String, Double>()
        for ((id, title) in perTitle) {
            val author = (byID[id]?.author ?: knownAuthors[id])?.takeIf { it.isNotEmpty() } ?: continue
            authors[author] = (authors[author] ?: 0.0) + title.seconds
        }
        val ranked = perTitle.values.sortedWith(compareByDescending<TitleTotal> { it.seconds }.thenBy { it.id })
        val people = authors.map { AuthorTotal(it.key, it.value) }
            .sortedWith(compareByDescending<AuthorTotal> { it.seconds }.thenBy { it.author })
        val heatDays = lastDays(358 + today.weekday, today)
        val peak = maxOf(1.0, heatDays.maxOf { it.totals.seconds })
        val heatmap = heatDays.map {
            val seconds = it.totals.seconds
            HeatDay(it, if (seconds > 0) minOf(4, 1 + (seconds / peak * 3.99).toInt()) else 0)
        }
        val finished = library.count { positions[it.id]?.let { p -> p.reset != true && p.done >= finishedThreshold } == true }
        return Report(window, sum(window), prior, streak(at, calendar), longest, periods(window), byKind,
            library.groupingBy { it.kind }.eachCount(), weekdays, hours, perTitle.size,
            ranked.take(6), people.take(6), finished, heatmap)
    }
}

class ActivityClock(at: Instant = Instant.now()) {
    companion object { val tickInterval = 5.seconds }
    private var lastTick = at
    private var lastRead: Instant? = null
    fun audioStarted(at: Instant = Instant.now()) { lastTick = at }
    fun readerInteracted(at: Instant = Instant.now()) { lastRead = at }
    fun viewedPages(pages: Int, of: LibraryItem, into: ActivityHistory, at: Instant = Instant.now(),
                    calendar: ZoneId = ZoneId.systemDefault()) {
        readerInteracted(at)
        into.record(of, pages = pages, at = at, calendar = calendar)
    }
    private fun elapsed(at: Instant) = Duration.between(lastTick, at).toMillis() / 1000.0
    fun audioPaused(item: LibraryItem?, ready: Boolean, into: ActivityHistory, at: Instant = Instant.now(),
                    calendar: ZoneId = ZoneId.systemDefault()) {
        if (item != null && ready) into.record(item, elapsed(at).coerceIn(0.0, 5.0), at = at, calendar = calendar)
        lastTick = at
    }
    fun tick(playing: LibraryItem? = null, seeking: Boolean = false, audioReady: Boolean = true,
             reading: LibraryItem? = null, pageReady: Boolean = true, readerVisible: Boolean = true,
             into: ActivityHistory, at: Instant = Instant.now(), calendar: ZoneId = ZoneId.systemDefault()) {
        val seconds = elapsed(at).coerceIn(0.0, 60.0)
        lastTick = at
        if (playing != null && !seeking && audioReady) into.record(playing, seconds, at = at, calendar = calendar)
        if (reading != null && pageReady && readerVisible && lastRead?.let { at < it.plusSeconds(300) } == true)
            into.record(reading, seconds, at = at, calendar = calendar)
    }
}
