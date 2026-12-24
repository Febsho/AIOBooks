package me.febsho.aiobooks.kit

import java.text.Normalizer
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.*

fun workKey(kind: BookKind, normalizedTitleAuthor: String) = "${kind.rawValue}|$normalizedTitleAuthor"

class LibraryWorks(
    items: List<LibraryItem>,
    private val positions: Map<String, Position>,
    private val selected: Map<String, String>,
    private val identity: (String, String) -> String,
) {
    fun key(item: LibraryItem) = workKey(item.kind, identity(item.title, item.author))
    private val groups = items.distinctBy { it.id }.groupBy(::key)

    fun versions(item: LibraryItem) = groups[key(item)].orEmpty()
    fun preferred(item: LibraryItem) = preferred(key(item), versions(item)) ?: item

    private fun preferred(key: String, candidates: List<LibraryItem>): LibraryItem? =
        candidates.firstOrNull { it.id == selected[key] } ?: candidates.maxWithOrNull(
            compareBy<LibraryItem> { positions[it.id]?.takeUnless { mark -> mark.reset == true }?.at ?: 0L }
                .thenBy { epochMillis(it.added) }.thenBy { it.id })

    fun collapse(items: List<LibraryItem>): List<LibraryItem> =
        items.groupBy(::key).mapNotNull { (key, candidates) -> preferred(key, candidates) }
}

fun epochMillis(stamp: Long): Long = if (stamp in 1 until 100_000_000_000L) stamp * 1000 else stamp

enum class WorkStatus { new, started, finished }

fun workStatus(position: Position?, finished: Boolean = false): WorkStatus = when {
    finished -> WorkStatus.finished
    position == null || position.reset == true -> WorkStatus.new
    position.done >= .95 -> WorkStatus.finished
    else -> WorkStatus.started
}

@Serializable
data class SmartCondition(val field: String = "text", val value: String = "")

@Serializable
data class SmartRule(val match: String = "any", val conditions: List<SmartCondition> = emptyList()) {
    fun matches(
        item: LibraryItem, position: Position?, status: WorkStatus, versions: Int, now: Long,
    ): Boolean {
        if (conditions.isEmpty()) return false
        fun test(condition: SmartCondition): Boolean {
            val words = condition.value.split(',').map(::searchText).filter(String::isNotEmpty)
            if (words.isEmpty()) return false
            fun contains(vararg fields: String?) = fields.any { field -> words.any { ruleMatches(it, field.orEmpty()) } }
            fun days() = condition.value.trim().toIntOrNull()?.takeIf { it >= 0 }?.times(86_400_000L)
            val added = epochMillis(item.added)
            val at = epochMillis(position?.at ?: 0)
            return when (condition.field) {
                "text" -> contains(item.title, item.author, item.facets["series"], item.facets["publisher"],
                    item.facets["genres"], item.facets["genre"])
                "title" -> contains(item.title)
                "author" -> contains(item.author)
                "series" -> contains(item.facets["series"])
                "genre" -> contains(item.facets["genres"], item.facets["genre"])
                "publisher" -> contains(item.facets["publisher"])
                "kind" -> item.kind.rawValue in words
                "language" -> (item.language?.takeIf(String::isNotBlank) ?: item.facets["language"])
                    ?.lowercase()?.substringBefore('-')?.substringBefore('_') in words
                "status" -> status.name in words
                "addedDays" -> days()?.let { added > 0 && now - added in 0..it } == true
                "idleDays" -> days()?.let { status == WorkStatus.started && at > 0 && now - at >= it } == true
                "versions" -> condition.value.trim().toIntOrNull()?.let { it > 0 && versions >= it } == true
                else -> false
            }
        }
        return when (match) {
            "all" -> conditions.all(::test)
            "any" -> conditions.any(::test)
            else -> false
        }
    }
}

private val accents = Regex("\\p{M}+")
fun searchText(value: String): String =
    Normalizer.normalize(value, Normalizer.Form.NFKD).replace(accents, "").lowercase().trim()

private val separators = Regex("[^\\p{L}\\p{N}]+")
private fun ruleText(value: String) = searchText(value).replace(separators, " ").trim()

/** Words match from their start; short ones only whole, so "thor" does not find "Hawthorne" or "Thorne". */
fun ruleMatches(word: String, field: String): Boolean {
    val wanted = ruleText(word)
    if (wanted.isEmpty()) return false
    val text = " ${ruleText(field)} "
    return if (wanted.length > 4) " $wanted" in text else " $wanted " in text || " ${wanted}s " in text
}

/** Retain properties added by newer clients, including nested rule properties, on edits. */
fun collectionUpdate(previous: JsonObject?, collection: UserCollection): JsonObject {
    val edited = kitJson.encodeToJsonElement(UserCollection.serializer(), collection).jsonObject
    val knownEdit = if (previous != null && previous["rule"] is JsonObject && collection.rule != null &&
        runCatching { kitJson.decodeFromJsonElement<SmartRule>(previous.getValue("rule")) }.getOrNull() == collection.rule
    ) edited + ("rule" to previous.getValue("rule")) else edited
    return JsonObject(previous.orEmpty() + knownEdit)
}
