package me.febsho.aiobooks.kit

import java.util.concurrent.TimeUnit
import kotlinx.coroutines.sync.*
import kotlinx.serialization.*
import kotlinx.serialization.json.*
import okhttp3.*
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.RequestBody.Companion.toRequestBody

data class ReadingGroup(val name: String, val works: List<Work>) {
    data class Work(val title: String, val number: Int?)
}

class ReadingOrder private constructor() {
    private val cache = mutableMapOf<String, Pair<Long, ByteArray>>()
    private val lock = Mutex()
    private val session = OkHttpClient.Builder().callTimeout(30, TimeUnit.SECONDS).build()

    suspend fun groups(name: String, kind: BookKind): List<ReadingGroup> {
        val data = fetch(request(name, kind == BookKind.manga), name)
        return if (kind == BookKind.manga) manga(data, name) else wiki(data, kind == BookKind.comic)
    }

    @Serializable private data class Work(val key: String, val language: List<String>?)
    @Serializable private data class Editions(val docs: List<Work>)

    suspend fun editionLanguages(name: String): Map<String, List<String>> {
        val url = "https://openlibrary.org/search.json".toHttpUrl().newBuilder()
            .addQueryParameter("q", name).addQueryParameter("fields", "key,language").addQueryParameter("limit", "100").build()
        val data = fetch(Request.Builder().url(url).build(), name)
        return kitJson.decodeFromString<Editions>(data.decodeToString()).docs.groupBy { it.key }
            .mapValues { (_, rows) -> rows.flatMap { it.language.orEmpty() } }
    }

    private suspend fun fetch(request: Request, name: String): ByteArray {
        if (name.isEmpty() || name.byteCount > 400) throw ClientError.invalidResourceURL
        val key = request.url.host + "/" + name
        lock.withLock { cache[key]?.let { if (it.first > System.currentTimeMillis()) return it.second } }
        val bytes = session.readResponse(request) { response ->
            if (response.code != 200) throw ClientError.invalidResponse
            val source = response.body.source()
            if (source.request(512L * 1024 + 1)) throw ClientError.bodyTooLarge
            source.readByteArray()
        }
        lock.withLock {
            if (cache.size >= 48) cache.clear()
            cache[key] = (System.currentTimeMillis() + 3600000) to bytes
        }
        return bytes
    }

    @Serializable private data class Field(val value: String)
    @Serializable private data class Results(val bindings: List<Map<String, Field>>)
    @Serializable private data class WikiResponse(val results: Results)
    @Serializable private data class Node(val title: Map<String, String?>, val format: String?)
    @Serializable private data class Edge(val relationType: String, val node: Node)
    @Serializable private data class Media(val title: Map<String, String?>, val relations: Map<String, List<Edge>>)
    @Serializable private data class MangaResponse(val data: Map<String, Media>)

    companion object {
        val shared = ReadingOrder()

        fun request(name: String, manga: Boolean): Request {
            if (manga) {
                val query = """
                    query(${'$'}name:String!){Media(search:${'$'}name,type:MANGA){
                      title{english romaji native} relations{edges{relationType node{title{english romaji native} type format}}}
                    }}
                """.trimIndent()
                val body = buildJsonObject {
                    put("query", query)
                    putJsonObject("variables") { put("name", name) }
                }
                return Request.Builder().url("https://graphql.anilist.co")
                    .post(body.toString().encodeToByteArray().toRequestBody("application/json".toMediaType()))
                    .header("Content-Type", "application/json").build()
            }
            val literal = kitJson.encodeToString(name)
            val query = """
                SELECT DISTINCT ?series ?seriesLabel ?workLabel ?number ?type WHERE {
                { ?series rdfs:label $literal@en } UNION { ?seed rdfs:label $literal@en ; wdt:P179 ?series }
                ?work p:P179 ?statement ; wdt:P31 ?type .
                ?statement ps:P179 ?series .
                OPTIONAL { ?statement pq:P1545 ?number }
                ?series rdfs:label ?seriesLabel . FILTER(lang(?seriesLabel)="en")
                ?work rdfs:label ?workLabel . FILTER(lang(?workLabel)="en")
                } LIMIT 300
            """.trimIndent()
            val url = "https://query.wikidata.org/sparql".toHttpUrl().newBuilder()
                .addQueryParameter("query", query).addQueryParameter("format", "json").build()
            return Request.Builder().url(url).header("User-Agent", "AIOBooks/1.0 (Android book reader)").build()
        }

        fun wiki(data: ByteArray, comic: Boolean): List<ReadingGroup> {
            val rows = kitJson.decodeFromString<WikiResponse>(data.decodeToString()).results.bindings
            val types = if (comic) setOf("Q140727568") else setOf("Q7725634", "Q47461344", "Q8261")
            return rows.groupBy { it["series"]?.value }.values.mapNotNull { group ->
                val name = group.first()["seriesLabel"]?.value ?: return@mapNotNull null
                val titles = mutableMapOf<String, Int>()
                for (row in group) {
                    val type = row["type"]?.value?.trimEnd('/')?.substringAfterLast('/') ?: continue
                    val title = row["workLabel"]?.value ?: continue
                    if (type !in types || title.matches(Regex("Q[0-9]+"))) continue
                    val issue = if (comic) Regex("#([0-9]+)$").find(title)?.groupValues?.get(1)?.toIntOrNull() else null
                    titles[title] = row["number"]?.value?.toIntOrNull() ?: issue ?: continue
                }
                if (titles.isEmpty()) return@mapNotNull null
                ReadingGroup(name, titles.map { ReadingGroup.Work(it.key, it.value) }
                    .sortedWith(compareBy({ it.number }, { it.title })))
            }.sortedBy { it.name }
        }

        fun manga(data: ByteArray, name: String): List<ReadingGroup> {
            val media = kitJson.decodeFromString<MangaResponse>(data.decodeToString()).data["Media"] ?: return emptyList()
            if (media.title.values.none { it.equals(name, true) }) return emptyList()
            val edges = media.relations["edges"].orEmpty()
            val labels = listOf("PREQUEL" to "Prequels", "MAIN" to "Selected manga", "SEQUEL" to "Sequels",
                "PARENT" to "Parent series", "SIDE_STORY" to "Side stories", "SPIN_OFF" to "Spin-offs")
            return labels.mapNotNull { (key, label) ->
                val titles = if (key == "MAIN") listOf(name) else edges.filter {
                    it.relationType == key && it.node.format in listOf("MANGA", "ONE_SHOT")
                }.mapNotNull { edge -> listOf("english", "romaji", "native").firstNotNullOfOrNull { edge.node.title[it] } }.sorted()
                if (titles.isEmpty()) null else ReadingGroup(label, titles.map { ReadingGroup.Work(it, null) })
            }
        }
    }
}
