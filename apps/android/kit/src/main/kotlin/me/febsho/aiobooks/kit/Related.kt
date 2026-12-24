package me.febsho.aiobooks.kit

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonPrimitive

@Serializable
data class RelatedTitles(
    val order: List<RelatedGroup> = emptyList(),
    val similar: List<Book> = emptyList(),
    val source: String = "",
)

@Serializable
data class RelatedGroup(val name: String, val works: List<RelatedWork> = emptyList())

@Serializable
data class RelatedWork(
    val title: String, val number: Double? = null, val label: String = "", val book: Book? = null,
)

suspend fun AIOBooksClient.related(
    title: String, author: String, kind: BookKind, id: String? = null,
    series: String? = null, subjects: List<String> = emptyList(),
): RelatedTitles = post("/related", fields(
    "id" to id?.takeIf(String::isNotBlank), "title" to title, "author" to author, "kind" to kind,
    "series" to series?.takeIf(String::isNotBlank),
    "subjects" to subjects.takeIf(List<String>::isNotEmpty)?.let { JsonArray(it.map(::JsonPrimitive)) },
))
