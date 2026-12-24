package me.febsho.aiobooks.kit

import kotlinx.serialization.ExperimentalSerializationApi
import kotlinx.serialization.Serializable
import kotlinx.serialization.descriptors.elementNames
import kotlinx.serialization.json.*

@Serializable
data class SavedAuthor(val name: String, val since: Long)

@Serializable
data class HiddenTitle(val id: String, val title: String, val author: String)

@Serializable
data class FinishedTitle(val key: String, val title: String, val author: String, val kind: BookKind, val at: Long)

@Serializable
data class UserRating(val key: String, val title: String, val author: String = "", val kind: BookKind, val stars: Int, val at: Long)

@Serializable
data class SavedState(
    val wishlist: List<Book> = emptyList(),
    val authors: List<SavedAuthor> = emptyList(),
    val hidden: List<HiddenTitle> = emptyList(),
    val yearGoal: Int = 0,
    val finished: List<FinishedTitle> = emptyList(),
    val ratings: List<UserRating> = emptyList(),
)

@Serializable
private data class AuthorNews(val books: List<Book> = emptyList())

suspend fun AIOBooksClient.saved(action: String = "get", fields: JsonObjectBuilder.() -> Unit = {}): SavedState =
    post("/saved", buildJsonObject { put("action", action); fields() })

suspend fun AIOBooksClient.authorNews(): List<Book> =
    post<AuthorNews>("/saved", buildJsonObject { put("action", "news") }).books


/** Keep provider fields intact when a catalog result is sent back as a wishlist entry. */
@OptIn(ExperimentalSerializationApi::class)
internal object CatalogBookSerializer : JsonTransformingSerializer<Book>(Book.generatedSerializer()) {
    private const val EXTRA = "_catalogFields"
    private val known = Book.generatedSerializer().descriptor.elementNames.toSet() - EXTRA

    override fun transformDeserialize(element: JsonElement): JsonElement {
        val fields = element.jsonObject
        val (knownFields, otherFields) = fields.entries.partition { it.key in known }
        return JsonObject(knownFields.associate { it.toPair() } +
            (EXTRA to JsonObject(otherFields.associate { it.toPair() })))
    }

    override fun transformSerialize(element: JsonElement): JsonElement {
        val fields = element.jsonObject
        return JsonObject(fields[EXTRA]?.jsonObject.orEmpty() + (fields - EXTRA))
    }
}
