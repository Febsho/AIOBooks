package me.febsho.aiobooks.kit

import java.time.LocalDate

data class YearReview(val year: Int, val seconds: Double, val finished: Int, val topAuthor: String?,
                      val longestStreak: Int, val months: List<Double>)

fun yearReview(year: Int, history: ActivityHistory, library: List<LibraryItem>, finished: Int): YearReview {
    val authors = library.associate { it.id to it.author }
    val totals = mutableMapOf<String, Double>()
    val months = MutableList(12) { 0.0 }
    var previous: LocalDate? = null
    var run = 0
    var best = 0
    val days = history.days.mapNotNull { (key, entries) ->
        val parts = key.split('-').mapNotNull { it.toIntOrNull() }
        val date = if (parts.size == 3 && parts[0] == year)
            runCatching { LocalDate.of(year, parts[1], parts[2]) }.getOrNull() else null
        date?.let { it to entries }
    }.sortedBy { it.first }
    for ((date, entries) in days) {
        val seconds = entries.values.sumOf { it.seconds.takeIf { value -> value.isFinite() && value > 0 } ?: 0.0 }
        months[date.monthValue - 1] += seconds
        if (entries.isEmpty()) continue
        run = if (previous?.plusDays(1) == date) run + 1 else 1
        best = maxOf(best, run)
        previous = date
        entries.forEach { (id, entry) ->
            val author = authors[id]?.takeIf { it.isNotBlank() } ?: return@forEach
            if (entry.seconds.isFinite() && entry.seconds > 0) totals[author] = totals.getOrDefault(author, 0.0) + entry.seconds
        }
    }
    val top = totals.entries.sortedWith(compareByDescending<Map.Entry<String, Double>> { it.value }.thenBy { it.key }).firstOrNull()
    return YearReview(year, months.sum(), finished, top?.key, best, months)
}
