package me.febsho.aiobooks.kit

import kotlin.test.*
import java.io.File
import java.io.IOException
import java.net.UnknownHostException
import java.nio.file.Files
import java.time.Instant
import java.time.ZoneOffset
import java.util.UUID
import javax.net.ssl.SSLHandshakeException
import kotlin.time.Duration.Companion.milliseconds
import kotlinx.coroutines.*
import kotlinx.serialization.json.*
import okio.Buffer
import okhttp3.*
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.ResponseBody.Companion.toResponseBody

class CoreTests {
    @Test fun serverAddressAndSparseModels() {
        assertEquals("https://books.example", ServerAddress(" Books.Example:443/ ").url.toString())
        assertEquals(8598, ServerAddress("http://[::1]:8598").url.port)
        assertEquals(8598, ServerAddress("http://127.0.0.1:8598").url.port)
        for (invalid in listOf("http://example.org", "http://localhost.example", "https://user@localhost", "https://host/path"))
            assertFailsWith<ClientError.invalidServerURL> { ServerAddress(invalid) }
        val book = kitJson.decodeFromString<Book>("""{"id":"abc","kind":"new-kind","year":2024,"future":true}""")
        assertTrue(book.title.isEmpty())
        assertEquals("new-kind", book.kind.rawValue)
        assertEquals(JsonPrimitive(2024), book.year)
        val search = kitJson.decodeFromString<SearchResponse>("""{"results":[{"orbit":3},{"id":"opaque"}]}""")
        assertEquals(3, (search.results.first() as SearchResult.Library).item.orbit)
        assertEquals("opaque", (search.results.last() as SearchResult.Release).item.id)
        val chapterRows = kitJson.decodeFromString<ChaptersResponse>("""{"rows":[{"chapterNumber":"2.5"},{"id":"ticket","pages":5}]}""")
        assertEquals("2.5", (chapterRows.rows.first() as ChapterRow.Menu).item.chapterNumber)
        assertEquals(5, (chapterRows.rows.last() as ChapterRow.Chapter).item.pages)
    }

    @Test fun playbackAndReaderPositions() {
        val tracks = listOf(AudioTrack(100.0, listOf(AudioChapter(30.0, "Chapter 2 - The_signal.mp3"))), AudioTrack(80.0))
        val player = PlayerState(2, tracks)
        val timeline = assertNotNull(player.timeline)
        assertEquals(listOf(0.0, 100.0), timeline.offsets)
        assertEquals("Chapter 2 · The signal", timeline.chapterTitle(1, "Book"))
        assertEquals(PlaybackLocation(1, 10.0), player.seek(PlaybackLocation(0, 95.0), 15.0, 100.0))
        assertEquals(70.0, player.progress(PlaybackLocation(1, 10.0), 80.0).left)
        assertEquals(99.7, player.scrub(1, 100.0)?.seconds)
        player.setSpeed(1.75)
        assertEquals(1.75, player.speed)
        player.setSleepTimer(PlayerState.SleepTimer.endOfTrack)
        assertEquals(PlayerState.TrackEnd.pause, player.trackEnded(0))
        assertEquals(PlayerState.TrackEnd.advance(PlaybackLocation(1, 0.0)), player.trackEnded(0))
        val now = Instant.now()
        player.setSleepTimer(PlayerState.SleepTimer.deadline(now))
        assertTrue(player.timerExpired(now))
        assertEquals(PlayerState.SleepTimer.off, player.sleepTimer)
        val fallback = PlayerState(2, listOf(tracks[0], null))
        assertNull(fallback.timeline)
        assertEquals(0.75, fallback.progress(PlaybackLocation(1, 40.0), 80.0).done)
        val mark = ReaderProgress.position(1, 2, 9, 20)
        assertEquals(0.75, mark.done)
        assertEquals(19, ReaderProgress.resumePage(mark, 1, 2, 40))
        assertEquals(1, ReaderProgress.resumeFile(Position(done = 0.75), 2))
    }

    @Test fun webActivityRulesAndReports() {
        val utc = ZoneOffset.UTC
        val monday = Instant.parse("2026-01-05T10:00:00Z")
        val tuesday = monday.plusSeconds(86400)
        val wednesday = tuesday.plusSeconds(86400)
        val audio = LibraryItem(id = "audio", title = "Audio", author = "A", kind = BookKind.audio)
        val reader = LibraryItem(id = "book", title = "Book", author = "A", kind = BookKind.ebook)
        val history = ActivityHistory()
        val clock = ActivityClock(monday)
        clock.viewedPages(2, reader, history, monday, utc)
        clock.tick(audio, reading = reader, into = history, at = monday.plusSeconds(5), calendar = utc)
        clock.tick(audio, seeking = true, reading = reader, into = history, at = monday.plusSeconds(300), calendar = utc)
        history.record(audio, 10.0, at = tuesday, calendar = utc)
        val report = history.report(ActivityHistory.Range.week, listOf(audio, reader),
            mapOf("book" to Position(done = 0.95)), wednesday, utc)
        assertEquals(ActivityHistory.Streak(2, 2), report.streak)
        assertEquals(15.0, report.totals.listening)
        assertEquals(5.0, report.totals.reading)
        assertEquals(2, report.totals.pages)
        assertEquals(2, report.totals.activeDays)
        assertEquals(1, report.finishedTitles)
        assertEquals(listOf(10.0, 10.0), report.secondsByWeekday.take(2))
        assertEquals(20.0, report.secondsByHour[10])
        assertEquals(20.0, report.topAuthors.first().seconds)
        assertEquals(audio.id, history.history(utc).first().rows.first().id)
        val roundTrip = kitJson.decodeFromString<ActivityHistory>(kitJson.encodeToString(history))
        assertEquals(history.days, roundTrip.days)
    }

    private fun response(request: Request, status: Int = 200, body: String = "", headers: Map<String, String> = emptyMap()) =
        Response.Builder().request(request).protocol(Protocol.HTTP_1_1).code(status).message("test")
            .body(body.toResponseBody()).apply { headers.forEach { (key, value) -> header(key, value) } }.build()

    private fun stubClient(host: String, store: SessionStore = MemorySessionStore(),
                           handler: (Request) -> Response = { error("Unexpected request") }): AIOBooksClient {
        val config = OkHttpClient.Builder().addInterceptor { chain ->
            try { handler(chain.request()) } catch (e: AssertionError) { throw IOException(e) }
        }.build()
        return AIOBooksClient(ServerAddress(host), store, config)
    }

    private fun session(host: String, name: String = "tester", sid: String = "test") = MemorySessionStore().apply {
        save(StoredSession(sid, name, Instant.now().plusSeconds(600)), "https://$host")
    }

    @Test fun savedCatalogFieldsAndOlderServer() = runBlocking {
        val host = "saved.example"
        val client = stubClient(host, session(host)) { request ->
            assertEquals("POST", request.method)
            assertEquals("/saved", request.url.encodedPath)
            assertEquals("sid=test", request.header("Cookie"))
            val body = Buffer().also { request.body!!.writeTo(it) }.readUtf8()
            val fields = kitJson.parseToJsonElement(body).jsonObject
            when (fields.getValue("action").jsonPrimitive.content) {
                "wish" -> {
                    assertEquals(JsonPrimitive("extra"), fields.getValue("book").jsonObject["providerId"])
                    response(request, body = """{"wishlist":[{"id":"one","title":"A Novel (Unabridged)",
                        "short":"A Novel","lang":"en","genres":["Fantasy"],"added":100}],"yearGoal":20}""")
                }
                "news" -> response(request, body = """{"books":[{"id":"two","title":"News"}]}""")
                else -> response(request, 404)
            }
        }
        val book = kitJson.decodeFromString<Book>("""{"id":"one","title":"A Novel","providerId":"extra"}""")
        val saved = client.saved("wish") { put("book", kitJson.encodeToJsonElement(book)) }
        assertEquals(20, saved.yearGoal)
        assertEquals("A Novel", saved.wishlist.single().displayTitle)
        assertEquals("en", saved.wishlist.single().lang)
        assertEquals(listOf("Fantasy"), saved.wishlist.single().genres)
        val news = client.authorNews().single()
        assertEquals("News", news.displayTitle)
        assertEquals("", news.lang)
        assertTrue(news.genres.isEmpty())
        assertEquals(404, assertFailsWith<ClientError.http> { client.saved() }.status)
    }

    @Test fun previewRetryAndSessionExpiry() = runBlocking {
        var count = 0
        val store = MemorySessionStore()
        val client = stubClient("preview.example", store) { request ->
            if (request.url.encodedPath == "/Users/AuthenticateByName") {
                assertEquals("application/json", request.header("Content-Type"))
                response(request, body = """{"username":"tester"}""",
                    headers = mapOf("Set-Cookie" to "sid=opaque; Secure; HttpOnly; Max-Age=43200"))
            } else {
                assertEquals("sid=opaque", request.header("Cookie"))
                if (request.url.encodedPath == "/cover/1") {
                    if (++count == 1) response(request, 202, headers = mapOf("Retry-After" to "0"))
                    else response(request, body = "image")
                } else response(request, 401, "<html>expired</html>")
            }
        }
        client.login("tester", "example")
        assertEquals("image", client.coverPreview(1).data.decodeToString())
        assertEquals(2, count)
        assertFailsWith<ClientError.invalidResourceURL> { client.resource("https://elsewhere.example/media") }
        assertNull(assertFailsWith<ClientError.unauthorized> { client.media("book", 0) }.message)
        assertNull(client.username)
        assertNull(store.load("https://preview.example"))
        assertNull(store.load("https://preview.example\ntester"))
    }

    @Test fun progressRetainsOfflineWritesAndResolvesConflict() = runBlocking {
        val host = "progress.example"
        var fail = true
        val id = "a".repeat(32)
        val client = stubClient(host, session(host)) {
            assertEquals("/progress", it.url.encodedPath)
            if (fail) throw UnknownHostException()
            response(it, body = """{"ok":true,"newer":{"at":100,"done":0.8,"file":0,"value":80}}""")
        }
        val sync = ProgressSync(client, "tester")
        sync.save(id, BookKind.audio, Position(at = 10, done = 0.1, value = 10.0))
        assertFailsWith<IOException> { sync.flush() }
        assertEquals(10.0, sync.snapshot.pending[id]?.value)
        sync.save(id, BookKind.audio, Position(at = 20, done = 0.2, value = 20.0))
        fail = false
        sync.flush()
        assertTrue(sync.snapshot.pending.isEmpty())
        assertEquals(80.0, sync.position(id)?.value)
        sync.reset(id)
        assertNull(sync.position(id))
        assertEquals(true, sync.snapshot.pending[id]?.reset)
    }

    private class Stop : Exception()
    @Test fun jobPollRecoversAfterTemporaryFailure() = runBlocking {
        var count = 0
        val client = stubClient("jobs.example") {
            assertEquals("/jobs", it.url.encodedPath)
            if (++count == 1) response(it, 503)
            else response(it, body = """{"jobs":[{"id":"job","active":true}]}""")
        }
        withTimeout(5000) {
            assertFailsWith<Stop> {
                client.pollJobs(50.milliseconds) {
                    assertEquals("job", it.jobs.first().id)
                    throw Stop()
                }
            }
        }
        assertEquals(2, count)
    }

    @Test fun playbackAndReaderFeedTheSameHistoryAndProgress() = runBlocking {
        val audio = LibraryItem(id = "a".repeat(32), title = "Audio", kind = BookKind.audio)
        val book = LibraryItem(id = "b".repeat(32), title = "Book", kind = BookKind.comic)
        val now = Instant.now()
        val sync = ProgressSync(stubClient("local.example"), "test")
        val state = PlayerState(2, List(2) { AudioTrack(1000.0) })
        for (time in listOf(899.5, 900.0)) {
            val mark = state.progress(PlaybackLocation(1, time), 1000.0)
            assertTrue(sync.save(audio.id, BookKind.audio, mark, now))
        }
        val spread = ReaderProgress.position(1, 2, 16, 20, 2)
        sync.save(book.id, BookKind.comic, spread, now)
        val positions = sync.snapshot.positions
        assertEquals(900.0, state.resume(positions[audio.id]).seconds)
        assertEquals(100.0, positions[audio.id]?.left)
        val page = positions.getValue(book.id)
        assertEquals(16, ReaderProgress.resumePage(page, 1, 2, 20))
        assertEquals(35, ReaderProgress.resumePage(page, 1, 2, 40))
        val history = ActivityHistory()
        val clock = ActivityClock(now)
        clock.audioPaused(audio, true, history, now.plusSeconds(8))
        clock.viewedPages(2, book, history, now.plusSeconds(8))
        clock.tick(reading = book, readerVisible = false, into = history, at = now.plusSeconds(68))
        val end = now.plusSeconds(73)
        clock.tick(reading = book, into = history, at = end)
        val report = history.report(ActivityHistory.Range.week, listOf(audio, book), positions, end)
        assertEquals(5.0, report.totals.listening)
        assertEquals(5.0, report.totals.reading)
        assertEquals(2, report.totals.pages)
        assertEquals(2, report.finishedTitles)
        assertEquals(book.id, history.history().first().rows.first().id)
        sync.reset(book.id)
        val after = history.report(library = listOf(audio, book), positions = sync.snapshot.positions, at = end)
        assertEquals(1, after.finishedTitles)
        assertEquals(2, after.titlesOpened)
    }

    @Test fun stalePullDoesNotReplaceNewerLocalEdit() = runBlocking {
        val host = "stale.example"
        val id = "a".repeat(32)
        var number = 0
        val client = stubClient(host, session(host)) {
            if (++number == 1) response(it, body = """{"ok":true,"newer":null}""")
            else response(it, body = """{"items":{"$id":{"at":5,"done":0.1,"value":10}},"now":100}""")
        }
        val sync = ProgressSync(client, "tester")
        sync.save(id, BookKind.audio, Position(at = 20, done = 0.6, value = 60.0))
        sync.synchronize()
        assertEquals(60.0, sync.position(id)?.value)
        assertEquals(20L, sync.snapshot.pending[id]?.at)
    }

    @Test fun staleClientCannotEraseReplacementSession() = runBlocking {
        val host = "session.example"
        val store = session(host, "one", "old")
        val old = stubClient(host, store) { response(it, 401) }
        val replacement = StoredSession("new", "two", Instant.now().plusSeconds(600))
        store.save(replacement, "https://$host")
        assertFailsWith<ClientError.unauthorized> { old.validateSession() }
        assertEquals(replacement, store.load("https://$host"))
        assertNull(old.username)
    }

    private fun temporary(block: suspend (File) -> Unit) = runBlocking {
        val root = Files.createTempDirectory("aio-test").toFile()
        try { block(root) } finally { root.deleteRecursively() }
    }

    @Test fun closedWriterCannotOverwriteReopenedProgress() = temporary { root ->
        val store = FileProgressStore(File(root, "progress"))
        val id = "b".repeat(32)
        val client = stubClient("reopen.example")
        val first = ProgressSync(client, "test", store)
        first.save(id, BookKind.comic, Position(value = 2.0))
        first.close()
        val second = ProgressSync(client, "test", store)
        second.reset(id)
        assertFailsWith<ClientError.sessionChanged> { first.save(id, BookKind.comic, Position(value = 3.0)) }
        assertEquals(true, store.load().pending[id]?.reset)
    }

    @Test fun sparseTrackerNamesDoNotDiscardTheList() {
        val data = """{"entries":[{"id":7,"title":null,"names":[null,"Alternate"],"authors":[null]}]}"""
        val entry = kitJson.decodeFromString<TrackerEntries>(data).entries.first()
        assertEquals(listOf("Alternate"), entry.names)
        assertTrue(entry.authors.isEmpty())
    }

    @Test fun offlinePagesResumeAndPublishAtomically() = temporary { root ->
        val account = File(root, "a")
        var library = OfflineLibrary(account)
        val item = LibraryItem(id = "book", kind = BookKind.ebook, files = listOf(LibraryFile("a.epub"), LibraryFile("b.epub")))
        library.update(listOf(item))
        val pending = library.prepare(item, ReaderOptions(width = 1200, layout = "360x780x20"))
        val paths = mutableListOf<String>()
        val client = stubClient("offline.example") {
            assertEquals("360x780x20", it.url.queryParameter("layout"))
            paths += it.url.encodedPath
            if (paths.size == 3) throw UnknownHostException()
            response(it, body = """{"count":2,"text":"${it.url.encodedPath}"}""")
        }
        assertFailsWith<IOException> { pending.transfer(client) {} }
        library = OfflineLibrary(account)
        assertEquals(listOf(item), library.items)
        assertEquals(false, library.titles[item.id]?.complete)
        assertTrue(OfflineLibrary(File(root, "b")).titles.isEmpty())
        val resumed = library.prepare(item, ReaderOptions(width = 800))
        assertEquals(1200, resumed.options.width)
        val result = resumed.transfer(client) {}
        assertEquals(5, paths.size)
        assertEquals(false, OfflineLibrary(account).titles[item.id]?.complete)
        library.publish(result)
        val local = OfflineLibrary(account).titles.getValue(item.id)
        assertTrue(local.complete)
        assertEquals("/reader/book/1/1", local.page(1, 1).text)
        library.update(emptyList())
        assertTrue(OfflineLibrary(account).titles.isEmpty())
        assertFailsWith<CancellationException> { library.publish(result) }
    }

    @Test fun offlineAudioFilesAndTimeline() = temporary { root ->
        val library = OfflineLibrary(root)
        val item = LibraryItem(id = "audio", kind = BookKind.audio,
            files = listOf(LibraryFile(ext = ".mp3"), LibraryFile(ext = "m4b")))
        val client = stubClient("audio-cache.example") {
            val path = it.url.encodedPath
            response(it, body = if (path == "/timeline/audio") """{"tracks":[{"duration":10},null]}""" else path)
        }
        val pending = library.prepare(item)
        assertNull(pending.audio(0))
        library.publish(pending.transfer(client) {})
        val restored = OfflineLibrary(root).titles.getValue(item.id)
        assertEquals(10.0, restored.timeline().tracks.first()?.duration)
        for (index in 0..1) assertEquals("/media/audio/$index", assertNotNull(restored.audio(index)).readText())
        library.remove(item.id)
        assertTrue(OfflineLibrary(root).titles.isEmpty())
    }

    @Test fun offlineIdentitySurvivesOnlyConnectivityFailure() = runBlocking {
        val host = "offline-identity.example"
        val store = MemorySessionStore()
        store.save(StoredSession("expired", "reader", Instant.EPOCH), "https://$host")
        var offline = true
        val client = stubClient(host, store) {
            assertNull(it.header("Cookie"))
            if (offline) throw UnknownHostException()
            response(it, 401)
        }
        assertTrue(assertFailsWith<IOException> { client.validateSession() }.isConnectivityFailure)
        assertEquals("reader", client.storedUsername)
        assertFalse(SSLHandshakeException("untrusted").isConnectivityFailure)
        offline = false
        assertFailsWith<ClientError.unauthorized> { client.validateSession() }
        assertNull(client.storedUsername)
    }

    @Test fun offlineCancellationAndOriginalFileFallback() = temporary { root ->
        val library = OfflineLibrary(root)
        val item = LibraryItem(id = "comic", kind = BookKind.comic, files = listOf(LibraryFile("one.CBR"), LibraryFile(ext = "cbz")))
        val client = stubClient("cancel.example") {
            if (it.url.encodedPath == "/media/comic/0") response(it, body = "original")
            else {
                assertEquals("/reader/comic/1/0", it.url.encodedPath)
                response(it, body = """{"count":1,"image":"data:image/png;base64,YQ=="}""")
            }
        }
        val pending = library.prepare(item)
        coroutineScope {
            val transfer = async {
                pending.transfer(client) { if (it >= 0.5) currentCoroutineContext().cancel() }
            }
            assertFailsWith<CancellationException> { transfer.await() }
        }
        assertEquals(false, OfflineLibrary(root).titles[item.id]?.complete)
        library.remove(item.id)
        val retry = library.prepare(item)
        assertNotEquals(pending.identity, retry.identity)
        library.publish(retry.transfer(client) {})
        val title = library.titles.getValue(item.id)
        assertEquals("original", assertNotNull(title.original(0)).readText())
        assertContentEquals("a".encodeToByteArray(), title.page(1, 0).inlineImage)
        assertNull(title.original(1))
    }

    @Test fun offlineFileSurvivesRelocationAndValidatesBeforeInstall() = temporary { root ->
        val old = File(root, "old")
        val current = File(root, "new")
        val path = "account/offline/${UUID.randomUUID()}/file-0.mp3"
        val task = OfflineFile(File(old, path), old)
        assertEquals(path, task.path)
        val file = OfflineFile(task.path, current)
        assertEquals(File(current, path), file.url)
        assertFailsWith<ClientError.invalidResourceURL> { OfflineFile("../$path", current) }
        assertFailsWith<ClientError.invalidResourceURL> { OfflineFile(file.url, old) }
        val directory = assertNotNull(file.url.parentFile)
        directory.mkdirs()
        val temp = File(root, "part")
        val original = "https://books.example/media/id/0".toHttpUrl()
        fun install(status: Int, final: HttpUrl = original) {
            response(Request.Builder().url(final).build(), status).use { file.install(temp, original, it) }
        }
        temp.writeText("")
        assertFailsWith<ClientError.invalidResponse> { install(200) }
        temp.writeText("track")
        assertFailsWith<ClientError.unauthorized> { install(401) }
        assertEquals(206, assertFailsWith<ClientError.http> { install(206) }.status)
        assertFailsWith<ClientError.invalidResourceURL> { install(200, "https://books.example:8443/media/id/0".toHttpUrl()) }
        install(200)
        assertEquals("track", file.url.readText())
        assertFalse(temp.exists())
        directory.deleteRecursively()
        temp.writeText("track")
        install(200)
        assertFalse(directory.exists())
    }

    @Test fun offlineFileBatchUsesSessionAndExpiresOnUnauthorized() = temporary { root ->
        val downloader = OfflineFileDownloader { files, _ ->
            assertEquals(setOf("/media/book/0", "/media/book/2"), files.values.map { it.url.encodedPath }.toSet())
            assertTrue(files.values.all { it.header("Cookie") == "sid=reader" })
            throw ClientError.unauthorized()
        }
        val library = OfflineLibrary(root)
        val item = LibraryItem(id = "book", kind = BookKind.ebook,
            files = listOf(LibraryFile("a.azw"), LibraryFile("b.epub"), LibraryFile("c.azw3")))
        val title = library.prepare(item)
        val host = "batch.example"
        val client = stubClient(host, session(host, "reader", "reader"))
        assertFailsWith<ClientError.unauthorized> { title.transfer(client, downloader) {} }
        assertNull(client.storedUsername)
        assertEquals(false, library.titles[item.id]?.complete)
    }
}
