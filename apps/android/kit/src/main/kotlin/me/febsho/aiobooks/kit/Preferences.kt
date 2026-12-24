package me.febsho.aiobooks.kit

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.*

@Serializable
data class PreferenceValue(val value: JsonElement, val at: Long)

@Serializable
data class PreferenceReply(val rev: Long, val values: Map<String, PreferenceValue>)

@Serializable
data class PreferenceLedger(
    val rev: Long = 0,
    val values: Map<String, PreferenceValue> = emptyMap(),
    val pending: Map<String, PreferenceValue> = emptyMap(),
) {
    operator fun get(key: String) = (pending[key] ?: values[key])?.value?.takeUnless { it is JsonNull }

    fun set(key: String, value: JsonElement, now: Long): PreferenceLedger {
        if (!key.matches(Regex("[a-z][A-Za-z0-9._-]{0,95}"))) return this
        // The server counts the ASCII JSON representation, including escaped Unicode.
        val encoded = value.toString()
        if (encoded.length + 5 * encoded.count { it.code > 127 } > 39_000) return this
        if ((get(key) ?: JsonNull) == value) return this
        val at = maxOf(now, 1, (pending[key]?.at ?: values[key]?.at ?: 0) + 1)
        return copy(pending = pending + (key to PreferenceValue(value, at)))
    }

    fun batch(): Map<String, PreferenceValue> = buildMap {
        var bytes = 100
        for ((key, value) in pending) {
            val size = key.length + kitJson.encodeToString(PreferenceValue.serializer(), value).encodeToByteArray().size + 8
            if (bytes + size >= 64_000 || this.size >= 500) break
            put(key, value)
            bytes += size
        }
    }

    fun merge(reply: PreferenceReply, sent: Map<String, PreferenceValue>): PreferenceLedger {
        val known = if (reply.rev < rev) emptyMap() else values
        val accepted = sent.filter { (key, row) -> key !in reply.values && (known[key]?.at ?: 0) < row.at }
        return PreferenceLedger(reply.rev, known + accepted + reply.values,
            pending.filter { (key, value) -> sent[key] != value })
    }
}

suspend fun AIOBooksClient.preferences(since: Long, changes: Map<String, PreferenceValue>): PreferenceReply =
    post("/preferences", fields("since" to since, "changes" to JsonObject(changes.mapValues {
        kitJson.encodeToJsonElement(PreferenceValue.serializer(), it.value)
    })))

val homeSections = listOf("continue", "stats", "goal", "recent", "next", "downloads", "collections", "wishlist", "finished", "library")

@Serializable
data class HomeLayout(val order: List<String> = homeSections, val hidden: List<String> = emptyList()) {
    fun normalized() = HomeLayout((order.filter { it in homeSections } + homeSections).distinct(),
        hidden.filter { it in homeSections }.distinct())
}

@Serializable
data class LibraryLayout(val view: String = "grid", val sort: String = "recent", val group: String = "")

@Serializable
data class UserCollection(
    val name: String, val items: List<String> = emptyList(), val created: Long = 0,
    val icon: String? = null, val rule: SmartRule? = null,
)

@Serializable
data class TitleSettings(val font: Int? = null, val speed: Double? = null)

@Serializable
data class DailyGoal(val minutes: Int)
