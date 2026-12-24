package me.febsho.aiobooks.kit

import kotlinx.serialization.*
import kotlinx.serialization.builtins.*
import kotlinx.serialization.encoding.*
import kotlinx.serialization.json.*

typealias JSONValue = JsonElement
typealias JSONObject = Map<String, JsonElement>
typealias Metadata = Map<String, String>

val kitJson = Json {
    ignoreUnknownKeys = true
    coerceInputValues = true
    explicitNulls = false
    encodeDefaults = true
}

@Serializable
@JvmInline
value class BookKind(val rawValue: String) {
    companion object {
        val audio = BookKind("audio")
        val ebook = BookKind("ebook")
        val comic = BookKind("comic")
        val manga = BookKind("manga")
    }
}

internal object CompactStrings : JsonTransformingSerializer<List<String>>(ListSerializer(String.serializer())) {
    override fun transformDeserialize(element: JsonElement) =
        JsonArray(element.jsonArray.filterNot { it === JsonNull })
}

@Serializable(with = SearchResult.Codec::class)
sealed interface SearchResult {
    data class Library(val item: Orbit) : SearchResult
    data class Release(val item: me.febsho.aiobooks.kit.Release) : SearchResult

    object Codec : KSerializer<SearchResult> {
        override val descriptor = JsonObject.serializer().descriptor
        override fun deserialize(decoder: Decoder): SearchResult {
            val input = decoder as JsonDecoder
            val obj = input.decodeJsonElement().jsonObject
            return if ("orbit" in obj) Library(input.json.decodeFromJsonElement(obj))
            else Release(input.json.decodeFromJsonElement(obj))
        }
        override fun serialize(encoder: Encoder, value: SearchResult) = when (value) {
            is Library -> encoder.encodeSerializableValue(kotlinx.serialization.serializer<Orbit>(), value.item)
            is Release -> encoder.encodeSerializableValue(kotlinx.serialization.serializer<me.febsho.aiobooks.kit.Release>(), value.item)
        }
    }
}

@Serializable(with = ChapterRow.Codec::class)
sealed interface ChapterRow {
    data class Chapter(val item: Release) : ChapterRow
    data class Menu(val item: ChapterMenu) : ChapterRow

    object Codec : KSerializer<ChapterRow> {
        override val descriptor = JsonObject.serializer().descriptor
        override fun deserialize(decoder: Decoder): ChapterRow {
            val input = decoder as JsonDecoder
            val obj = input.decodeJsonElement().jsonObject
            return if ("id" in obj) Chapter(input.json.decodeFromJsonElement(obj))
            else Menu(input.json.decodeFromJsonElement(obj))
        }
        override fun serialize(encoder: Encoder, value: ChapterRow) = when (value) {
            is Chapter -> encoder.encodeSerializableValue(kotlinx.serialization.serializer<Release>(), value.item)
            is Menu -> encoder.encodeSerializableValue(kotlinx.serialization.serializer<ChapterMenu>(), value.item)
        }
    }
}

internal object LibraryFacetsSerializer : JsonTransformingSerializer<Metadata>(
    MapSerializer(String.serializer(), String.serializer()),
) {
    override fun transformDeserialize(element: JsonElement) = JsonObject(
        element.jsonObject.mapNotNull { (key, value) ->
            (value as? JsonPrimitive)?.contentOrNull?.let { key to JsonPrimitive(it) }
        }.toMap(),
    )
}
