package me.febsho.aiobooks.kit

import java.time.Instant
import java.time.ZoneOffset
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.*
import okhttp3.*
import okhttp3.ResponseBody.Companion.toResponseBody
import okio.Buffer
import kotlin.test.*

class LibraryWorksTests {
    private val now = 1_800_000_000_000L
    private val day = 86_400_000L
    private val older = LibraryItem("a", title = "Café Society", author = "Jo Turner", kind = BookKind.audio,
        added = now - day * 20, language = "en-GB",
        facets = mapOf("genre" to "Mình Mystery", "publisher" to "Éditions du Nord", "series" to "City Tales"))
    private val newer = older.copy(id = "b", title = "  CAFÉ SOCIETY  ", added = now - day * 4)
    private val ebook = newer.copy(id = "e", kind = BookKind.ebook)

    private fun works(positions: Map<String, Position> = emptyMap(), selected: Map<String, String> = emptyMap()) =
        LibraryWorks(listOf(older, newer, ebook), positions, selected) { title, author ->
            "${title.lowercase().trim()}|${author.lowercase().trim()}"
        }

    @Test fun versionSelectionUsesKindThenPreferenceProgressAndAdded() {
        val library = listOf(older, newer, ebook)
        val defaults = works()
        assertEquals("audio|café society|jo turner", defaults.key(older))
        assertEquals(listOf(newer, ebook), defaults.collapse(library))
        assertEquals(listOf(older, newer), defaults.versions(older))
        val progress = mapOf("a" to Position(at = now - 10, done = .3), "b" to Position(at = now, reset = true))
        assertEquals(older, works(progress).preferred(newer))
        assertEquals(newer, works(progress, mapOf(defaults.key(older) to "b")).preferred(older))
        assertEquals(older, works(progress, mapOf(defaults.key(older) to "e")).preferred(newer))
        assertEquals(listOf(newer), works(progress).collapse(listOf(newer)))
    }

    @Test fun statisticsCombineActivityFromVersionsUnderThePreferredTitle() {
        val today = Instant.ofEpochMilli(now)
        val activity = ActivityHistory().apply {
            record(older, 45.0, at = today, calendar = ZoneOffset.UTC)
            record(newer, 12.0, at = today, calendar = ZoneOffset.UTC)
        }
        val report = activity.report(ActivityHistory.Range.week, listOf(newer), at = today, calendar = ZoneOffset.UTC,
            representativeIDs = mapOf(older.id to newer.id))
        assertEquals(1, report.titlesOpened)
        assertEquals(newer.id, report.topTitles.single().id)
        assertEquals(57.0, report.topTitles.single().seconds)
        assertEquals("Jo Turner", report.topAuthors.single().author)
    }

    @Test fun smartRulesUseAccentsListsDatesAndWorkStatus() {
        val mark = Position(at = now - day * 35, done = .25)
        fun check(field: String, value: String, status: WorkStatus = WorkStatus.started) =
            SmartRule("any", listOf(SmartCondition(field, value))).matches(older, mark, status, 2, now)
        assertTrue(check("text", "absent, cafe"))
        assertTrue(check("title", "CAFE"))
        assertTrue(check("author", "turner"))
        assertTrue(check("series", "city"))
        assertTrue(check("genre", "noir, minh"))
        assertTrue(check("publisher", "nord, editions"))
        assertTrue(check("kind", "ebook, AUDIO"))
        assertFalse(check("kind", "aud"))
        assertTrue(check("language", "en"))
        assertTrue(check("status", "started"))
        assertFalse(check("status", "new"))
        assertTrue(check("addedDays", "20"))
        assertFalse(check("addedDays", "19"))
        assertTrue(check("idleDays", "30"))
        assertFalse(check("idleDays", "30", WorkStatus.finished))
        assertFalse(check("idleDays", "bad"))
        assertTrue(check("versions", "2"))
        assertFalse(check("versions", "3"))
        assertFalse(check("unknown", "cafe"))
        assertEquals(WorkStatus.new, workStatus(mark.copy(reset = true)))
        assertEquals(WorkStatus.started, workStatus(mark))
        assertEquals(WorkStatus.finished, workStatus(mark.copy(done = 1.0)))
        val rule = SmartRule("all", listOf(SmartCondition("title", "cafe"), SmartCondition("unused", "yes")))
        assertFalse(rule.matches(older, mark, WorkStatus.started, 2, now))
        assertTrue(rule.copy(match = "any").matches(older, mark, WorkStatus.started, 2, now))
        assertFalse(rule.copy(conditions = emptyList()).matches(older, mark, WorkStatus.started, 2, now))
        assertTrue(SmartRule("any", listOf(SmartCondition("addedDays", "20")))
            .matches(older.copy(added = older.added / 1000), mark, WorkStatus.started, 2, now))
    }

    @Test fun collectionEditsPreserveUnknownProperties() {
        val original = kitJson.parseToJsonElement("""
            {"name":"My collection","items":["a"],"created":123,"icon":"bolt","color":"mint",
             "rule":{"match":"any","conditions":[{"field":"publisher","value":"Nord","newKey":"value"}],"future":true}}
        """.trimIndent()).jsonObject
        val collection = kitJson.decodeFromJsonElement<UserCollection>(original)
        val result = collectionUpdate(original, collection.copy(name = "Renamed", items = listOf("b")))
        assertEquals(original["color"], result["color"])
        assertEquals(original["rule"], result["rule"])
        assertEquals(JsonPrimitive("Renamed"), result["name"])
        assertEquals(JsonArray(listOf(JsonPrimitive("b"))), result["items"])
        assertNull(kitJson.decodeFromString<UserCollection>("""{"name":"Old","items":[],"created":10}""").rule)
    }

    @Test fun ruleWordsMatchFromTheirStart() {
        for ((word, field, expected) in listOf(
            Triple("thor", "Nathaniel Hawthorne", false), Triple("thor", "Thor: God of Thunder", true),
            Triple("idw", "Midwest Tales", false), Triple("spider-man", "Spider Man", true),
            Triple("love", "Love Stories", true), Triple("boom", "BOOM! Studios", true),
            Triple("thriller", "Thrillers", true), Triple(" ", "Anything", false),
        )) assertEquals(expected, ruleMatches(word, field), "$word in $field")
    }

    @Test fun newEndpointsSendKindAndDecodeRelatedAuthorAndLibraryVersions() = runBlocking {
        val paths = mutableListOf<String>()
        val transport = OkHttpClient.Builder().addInterceptor { chain ->
            val request = chain.request()
            val path = request.url.encodedPath
            paths += path
            val body = kitJson.parseToJsonElement(Buffer().apply { request.body!!.writeTo(this) }.readUtf8()).jsonObject
            val kind = body["kind"]?.jsonPrimitive?.content
            var status = 200
            val json = when (path) {
                "/Users/AuthenticateByName" -> """{"username":"reader"}"""
                "/related" -> {
                    assertEquals("manga", kind)
                    assertEquals("Boruto", body["title"]?.jsonPrimitive?.content)
                    assertEquals("anilist:1", body["id"]?.jsonPrimitive?.content)
                    assertEquals("Naruto", body["series"]?.jsonPrimitive?.content)
                    assertEquals(JsonArray(listOf(JsonPrimitive("Action"))), body["subjects"])
                    """{"source":"AniList","order":[{"name":"Reading order","works":[
                       {"title":"First","number":null,"label":"Prequel","book":null},
                       {"title":"Second","number":1.5,"label":"","book":{"id":"manga:2","title":"Second","kind":"manga"}}]}],
                       "similar":[{"id":"manga:3","title":"Third","kind":"manga"}]}"""
                }
                "/author" -> {
                    assertEquals("comic", kind)
                    assertEquals("en", body["lang"]?.jsonPrimitive?.content)
                    """{"name":"Writer","books":[{"id":"comic:1","kind":"comic","released":"2026-01-01","number":2.5,"votes":7,"series":"Anthology"}],
                       "about":{"image":"/author.jpg","url":"https://example.test/author","description":"About the author"}}"""
                }
                "/library" -> """{"items":[{"id":"a","kind":"audio","added":1800000000000,
                    "version":"M4B · Ray Porter · 512 MB","facets":{"publisher":"Example Press","year":2024}},{"id":"b"}]}"""
                "/download/review", "/download" -> {
                    assertEquals(JsonPrimitive("release"), body["id"])
                    if (body["another"] == JsonPrimitive(true)) {
                        if (path == "/download") {
                            assertEquals(JsonPrimitive("review"), body["reviewId"])
                            assertEquals(JsonPrimitive(true), body["stream"])
                        } else assertNull(body["stream"])
                        """{"reviewId":"review","jobId":"job","ok":true}"""
                    } else {
                        status = 409
                        """{"error":"Already in My Library","exists":true}"""
                    }
                }
                else -> error("Unexpected path $path")
            }
            Response.Builder().request(request).protocol(Protocol.HTTP_1_1).code(status).message("OK")
                .header("Set-Cookie", "sid=fixture; Max-Age=34560000; Path=/").body(json.toResponseBody()).build()
        }.build()
        val client = AIOBooksClient(ServerAddress("https://example.test"), MemorySessionStore(), transport)
        client.login("reader", "fixture")
        val related = client.related("Boruto", "Writer", BookKind.manga, "anilist:1", "Naruto", listOf("Action"))
        assertEquals("AniList", related.source)
        assertNull(related.order.single().works.first().book)
        assertEquals(1.5, related.order.single().works.last().number)
        assertEquals("manga:2", related.order.single().works.last().book?.id)
        assertEquals("Third", related.similar.single().title)
        val author = client.author("Writer", "en", BookKind.comic)
        assertEquals("About the author", author.about?.description)
        val book = author.books.single()
        assertEquals(2.5, book.seriesNumber)
        assertEquals(7, book.authorVotes)
        assertEquals("Anthology", book.authorSeries)
        assertEquals("2026-01-01", book.releaseDate)
        val library = client.library().items
        assertEquals(1_800_000_000_000L, library.first().added)
        assertEquals("M4B · Ray Porter · 512 MB", library.first().version)
        assertEquals("2024", library.first().facets["year"])
        assertEquals("Example Press", library.first().facets["publisher"])
        assertNull(library.last().version)
        val selection = ReleaseSelection("release", another = true)
        val review = client.reviewDownload(selection)
        assertEquals("job", client.startDownload(selection, review.reviewId, stream = true).jobId)
        val duplicate = assertFailsWith<ClientError.http> { client.reviewDownload(selection.copy(another = false)) }
        assertEquals(409, duplicate.status)
        assertTrue(duplicate.exists)
        assertEquals(listOf("/Users/AuthenticateByName", "/related", "/author", "/library", "/download/review", "/download", "/download/review"), paths)
        assertFalse("another" in ReleaseSelection("ordinary").body)
    }
}
