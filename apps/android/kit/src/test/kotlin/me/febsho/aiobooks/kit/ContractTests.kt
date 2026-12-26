package me.febsho.aiobooks.kit

import java.time.Instant
import java.time.ZoneOffset
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.*
import okhttp3.*
import okhttp3.ResponseBody.Companion.toResponseBody
import okio.Buffer
import kotlin.test.*

class ContractTests {
    @Test fun preferenceDeltaPreservesConcurrentEditAndDeletion() {
        val old = PreferenceLedger()
            .set("goal", JsonPrimitive(30), 100)
            .set("collection.xyz", JsonPrimitive("Test collection"), 120)
        val sent = old.batch()
        val concurrent = old.set("goal", JsonPrimitive(45), 140)
            .set("collection.xyz", JsonNull, 150)
        val merged = concurrent.merge(PreferenceReply(3, sent), sent)
        assertEquals(3L, merged.rev)
        assertEquals(JsonPrimitive(45), merged["goal"])
        assertNull(merged["collection.xyz"])
        assertEquals(JsonNull, merged.batch().getValue("collection.xyz").value)
        val remote = PreferenceValue(JsonPrimitive(60), 170)
        val accepted = merged.merge(PreferenceReply(4, mapOf("goal" to remote)), merged.batch())
        assertEquals(JsonPrimitive(60), accepted["goal"])
        assertNull(accepted["collection.xyz"])
        assertTrue(accepted.pending.isEmpty())
        assertEquals(accepted, accepted.set("invalid key", JsonPrimitive(0), 180))
    }

    @Test fun preferencesRemainBelowServerBodyLimit() {
        val ledger = (1..5).fold(PreferenceLedger()) { state, n -> state.set("collection.$n", JsonPrimitive("a".repeat(32_000)), n.toLong()) }
        assertEquals(1, ledger.batch().size)
        assertTrue(HomeLayout(listOf("library", "unknown", "continue", "library"), listOf("stats", "unknown"))
            .normalized().order.take(2) == listOf("library", "continue"))
        assertEquals(listOf("stats"), HomeLayout(hidden = listOf("stats", "unknown", "stats")).normalized().hidden)
    }

    @Test fun readerLayoutMatchesPhoneAndTabletGeometry() {
        assertEquals(ReaderOptions(width = 1170, layout = "390x844x17"),
            readerOptions(390.0, 844.0, 3.0, false, true, 17, "Fit page"))
        assertEquals(ReaderOptions(width = 1024, layout = "512x900x24"),
            readerOptions(1024.0, 900.0, 2.0, true, true, 24, "Fit page"))
        assertEquals(ReaderOptions(width = 800),
            readerOptions(390.0, 410.0, 2.0, false, false, 17, "Fit page"))
        assertEquals(listOf(SearchHit(4, "Before ", "A test", " ends")),
            pageSearch("Before A\ntest ends", "a  test", 4))
    }

    @Test fun completionRequiresCoverageAndNaturalArrival() {
        val pages = Coverage().add(0.0, .35).add(.2, .60).add(.20, .30)
        assertEquals(.60, pages.fraction, .0001)
        assertFalse(pages.readerFinished(lastPage = true, turned = false, total = 100))
        assertTrue(pages.readerFinished(lastPage = true, turned = true, total = 100))
        assertFalse(Coverage().readerFinished(lastPage = true, turned = true, total = 5))
        assertTrue(Coverage().readerFinished(lastPage = true, turned = true, total = 4))
        val listened = Coverage().add(.1, .6).add(.2, .5)
        assertFalse(listened.audioFinished(endedWhilePlaying = false))
        assertTrue(listened.audioFinished(endedWhilePlaying = true))
        assertNull(audioInterval(8.0, 308.0, .25, 2.0))
        assertEquals(Coverage.Span(8.0, 8.5), audioInterval(8.0, 8.5, .25, 2.0))
    }

    @Test fun finishCoverageWeightsFilesByActualPageAndTrackLengths() {
        val seen = ReadingCoverage().see(0, 100, "phone", 40, 99).see(1, 2, "phone", 1, 1)
        assertFalse(seen.finished(1, 2, 1, true))
        val finished = seen.see(0, 100, "phone", 39, 40)
        assertTrue(finished.finished(1, 2, 1, true))
        assertFalse(finished.see(0, 110, "tablet", 107, 108).finished(1, 2, 1, true))
        assertFalse(finished.finished(1, 2, 1, false))

        val listened = ListeningCoverage().track(0, 100.0).track(1, 10.0)
            .hear(0, Coverage.Span(0.0, 44.0)).hear(1, Coverage.Span(0.0, 10.0))
        assertFalse(listened.finished(2, true))
        assertTrue(listened.hear(0, Coverage.Span(43.0, 45.0)).finished(2, true))
        assertFalse(listened.hear(0, Coverage.Span(44.0, 50.0)).finished(2, false))
    }

    @Test fun seriesAndYearReviewUseRecordedActivity() {
        val first = LibraryItem("a", title = "Book #1", author = "Writer", kind = BookKind.audio, facets = mapOf("series" to "Saga"))
        val second = first.copy(id = "b", title = "Book #2")
        val third = first.copy(id = "c", title = "Book #10")
        val books = listOf(third, first, second)
        assertEquals(second, nextInSeries(first, books))
        val runs = ActivityHistory().apply {
            record(first, 120.0, at = Instant.parse("2026-02-01T10:00:00Z"), calendar = ZoneOffset.UTC)
            record(first, 60.0, at = Instant.parse("2026-02-02T10:00:00Z"), calendar = ZoneOffset.UTC)
            record(first, 600.0, at = Instant.parse("2025-02-02T10:00:00Z"), calendar = ZoneOffset.UTC)
        }
        val review = yearReview(2026, runs, books, 1)
        assertEquals(180.0, review.seconds)
        assertEquals(180.0, review.months[1])
        assertEquals("Writer", review.topAuthor)
        assertEquals(2, review.longestStreak)
        assertEquals(1, review.finished)
    }

    @Test fun serverRoutesUseSharedQueriesAndTranslatePreparingStatus() = runBlocking {
        var translated = false
        val transport = OkHttpClient.Builder().addInterceptor { chain ->
            val request = chain.request()
            val url = request.url
            val (code, json) = when (url.encodedPath) {
                "/Users/AuthenticateByName" -> 200 to """{"username":"reader"}"""
                "/preferences" -> {
                    val body = kitJson.parseToJsonElement(Buffer().apply { request.body!!.writeTo(this) }.readUtf8()).jsonObject
                    assertEquals(5L, body.getValue("since").jsonPrimitive.long)
                    assertEquals(JsonNull, body["changes"]!!.jsonObject["collection.xyz"]!!.jsonObject["value"])
                    200 to """{"rev":6,"values":{"collection.xyz":{"value":null,"at":100}}}"""
                }
                "/author" -> 200 to """{"name":"Author","books":[{"id":"audible:example","released":"2026-07-01","number":2.5,"votes":400}]}"""
                "/reader/id/0/search" -> {
                    assertEquals("a & b", url.queryParameter("q"))
                    assertEquals("390x800x17", url.queryParameter("layout"))
                    200 to """{"hits":[{"page":2,"before":"","match":"a & b","after":""}],"more":true}"""
                }
                "/reader/id/0/contents" -> 200 to """{"chapters":[{"page":1,"title":"Start","level":2}]}"""
                "/reader/id/0/2/translated" -> {
                    assertEquals("de", url.queryParameter("lang"))
                    assertEquals("1200", url.queryParameter("w"))
                    if (!translated) {
                        translated = true
                        202 to """{"preparing":0.5}"""
                    } else 200 to """{"count":5,"image":"","text":"Hallo","source":"en","translated":true}"""
                }
                else -> error("Unexpected URL")
            }
            Response.Builder().request(request).protocol(Protocol.HTTP_1_1).code(code).message("OK")
                .apply { if (url.encodedPath == "/Users/AuthenticateByName") header("Set-Cookie", "sid=demo; Max-Age=34560000") }
                .body(json.toResponseBody()).build()
        }.build()
        val store = MemorySessionStore()
        val client = AIOBooksClient(ServerAddress("https://contract.example"), store, transport)
        client.login("reader", "test")
        val storageKey = "https://contract.example/\nreader"
        val saved = store.load(storageKey) ?: store.load(storageKey.replace("/\n", "\n"))
        assertNotNull(saved)
        assertTrue(saved.expiresAt > Instant.now().plusSeconds(399 * 86400L))
        assertEquals(6L, client.preferences(5, mapOf("collection.xyz" to PreferenceValue(JsonNull, 100))).rev)
        val author = client.author("Author").books.single()
        assertEquals("2026-07-01", author.releaseDate)
        assertEquals(2.5, author.seriesNumber)
        assertTrue(client.readerSearch("id", 0, "a & b", "390x800x17").more)
        assertEquals(2, client.readerContents("id", 0, "390x800x17").chapters.single().level)
        val options = ReaderOptions(width = 1200, layout = "390x800x17")
        assertEquals(TranslationReply.Preparing(.5), client.translatedPage("id", 0, 2, "de", options))
        assertEquals("Hallo", assertIs<TranslationReply.Ready>(client.translatedPage("id", 0, 2, "de", options)).page.text)
    }
}
