package me.febsho.aiobooks.kit

private val numberedTitle = Regex("""(?i)(?:\b(?:book|volume|vol\.?|part|band|bd\.?|teil|tome|issue)\s*|#)\s*(\d+(?:\.\d+)?)""")
private val trailingNumber = Regex("""\s+#?(\d{1,3})\s*(?:\(\d{4}\))?$""")
private fun numberIn(item: LibraryItem) = numberedTitle.find(item.title)
    ?: if (item.kind == BookKind.comic) trailingNumber.find(item.title) else null
private val numberValue = Regex("""\d+(?:\.\d+)?""")
private fun seriesName(value: String) = value.trim { !it.isLetterOrDigit() }

fun libraryGroup(item: LibraryItem, group: String): String = when (group) {
    "author" -> item.author
    "series" -> seriesLabel(item)
    "genres" -> item.facets["genres"].orEmpty()
    else -> ""
}.substringBefore(',').trim()

private fun seriesLabel(item: LibraryItem): String {
    val facet = item.facets["series"].orEmpty()
    val facetIndex = numberedTitle.find(facet)?.range?.first
    if (facetIndex != null) return seriesName(facet.take(facetIndex))
    if (facet.isNotBlank()) return seriesName(facet)
    val titleIndex = numberIn(item)?.range?.first ?: return ""
    return seriesName(item.title.take(titleIndex))
}

fun sortLibrary(items: List<LibraryItem>, sort: String, positions: Map<String, Position>): List<LibraryItem> {
    val order = when (sort) {
        "added" -> compareByDescending<LibraryItem> { it.added }
        "author" -> compareBy { it.author.lowercase() }
        "progress" -> compareByDescending { positions[it.id]?.takeUnless { it.reset == true }?.done ?: 0.0 }
        "title" -> compareBy { it.title.lowercase() }
        else -> compareByDescending { positions[it.id]?.takeUnless { it.reset == true }?.at ?: 0L }
    }
    return items.sortedWith(order.thenBy { it.title.lowercase() }.thenBy { it.id })
}

fun seriesNumber(item: LibraryItem): Double? =
    (listOf("seriesNumber", "series_number", "seriesIndex", "series_index", "volume", "number", "position")
        .firstNotNullOfOrNull { key -> item.facets[key]?.let { numberValue.find(it)?.value?.toDoubleOrNull() } })
        ?: numberedTitle.find(item.facets["series"].orEmpty())?.groupValues?.get(1)?.toDoubleOrNull()
        ?: numberIn(item)?.groupValues?.get(1)?.toDoubleOrNull()

fun nextInSeries(item: LibraryItem, library: List<LibraryItem>): LibraryItem? {
    val series = seriesLabel(item).takeIf { it.isNotBlank() } ?: return null
    val current = seriesNumber(item) ?: return null
    return library.asSequence()
        .filter { it.id != item.id && it.kind == item.kind && seriesLabel(it).equals(series, true) }
        .mapNotNull { other -> seriesNumber(other)?.let { it to other } }
        .filter { it.first > current }
        .minByOrNull { it.first }?.second
}
