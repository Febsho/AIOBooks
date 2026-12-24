package me.febsho.aiobooks.kit

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put

@Serializable
data class Achievement(val id: String, val name: String, val about: String, val value: Int, val goal: Int,
                       val earned: Boolean)

/** [finished] counts the finished titles of this profile. */
@Serializable
data class Achievements(val achievements: List<Achievement> = emptyList(), val finished: Int = 0)

@Serializable
data class Fellow(val name: String, val done: Double)

@Serializable
data class Together(val share: Boolean = false, val readers: List<Fellow> = emptyList())

suspend fun AIOBooksClient.achievements(account: String): Achievements =
    post("/achievements", buildJsonObject {}, account)

/** Who else is how far in a title. [share] turns showing places on or off. */
suspend fun AIOBooksClient.together(item: String? = null, share: Boolean? = null, account: String): Together =
    post("/together", buildJsonObject {
        item?.let { put("item", it) }
        share?.let { put("share", it) }
    }, account)
