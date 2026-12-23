package me.febsho.aiobooks.kit

import kotlin.test.*
import kotlinx.coroutines.runBlocking

class DevServerTests {
    @Test fun devServerIntegration() = runBlocking {
        val address = ServerAddress(System.getenv("AIOBOOKS_TEST_URL") ?: return@runBlocking)
        val username = System.getenv("AIOBOOKS_TEST_USERNAME") ?: "tester"
        val password = System.getenv("AIOBOOKS_TEST_PASSWORD") ?: "tester-local-only"
        val store = MemorySessionStore()
        val client = AIOBooksClient(address, store)
        assertEquals(username, client.login(username, password).username)
        // login now saves by profile, including when started without a profile.
        val key = "${address.url}\n$username"
        val originalSession = assertNotNull(store.load(key))
        val restored = AIOBooksClient(address, store, profile = username)
        assertEquals(username, restored.validateSession().username)
        val book = restored.catalog(BookKind.audio).groups.flatMap { it.items }.first()
        assertEquals(book.id, restored.detail(book.id).book?.id)
        restored.ratings(listOf(book.id))
        restored.recommendations(BookKind.audio)
        restored.jobs()
        restored.connections()
        restored.aidokuSources()
        restored.trackingStatus()
        restored.syncStatus()
        val library = restored.library()
        val audio = library.items.first { it.title == "The Lantern Signal" }
        assertEquals(3, audio.files.size)
        val media = restored.media(audio.id, 0, "bytes=0-63")
        assertEquals(206, media.response.code)
        assertTrue(media.response.header("Content-Range")?.startsWith("bytes 0-63/") == true)
        assertEquals(64, media.data.size)
        assertTrue(restored.libraryCover(audio.id).data.isNotEmpty())
        val timeline = restored.timeline(audio.id)
        assertEquals(audio.files.size, timeline.tracks.size)
        if (timeline.tracks.all { it != null }) assertTrue((PlaybackTimeline(timeline.tracks)?.chapters?.size ?: 0) >= 4)
        assertEquals(audio.title, restored.readMetadata(audio.id).values["title"])
        val comic = library.items.first { it.kind == BookKind.comic }
        val page = restored.readerPage(comic.id, 0, 0)
        assertTrue(page.count > 0)
        assertTrue(page.inlineImage?.isNotEmpty() == true)
        assertEquals(200, restored.readerImage(comic.id, 0, 0).response.code)
        val textItem = library.items.first { it.files.firstOrNull()?.name?.endsWith(".txt") == true }
        assertTrue(restored.readerPage(textItem.id, 0, 0).text.isNotEmpty())
        for (item in library.items.filter { it.kind != BookKind.audio }) {
            val first = restored.readerPage(item.id, 0, 0, ReaderOptions(width = 800, layout = "360x640x17"))
            assertTrue(first.count > 0)
            assertTrue(first.inlineImage != null || first.text.isNotEmpty())
        }
        for (kind in listOf(BookKind.ebook, BookKind.comic, BookKind.manga)) {
            val title = restored.catalog(kind).groups.flatMap { it.items }.firstOrNull()
            if (title != null && kind != BookKind.ebook) {
                restored.chapters(title.id, "", 0, menu = true)
                if (kind == BookKind.manga) restored.chapterList(title.id)
            }
        }
        restored.search(book.title, BookKind.audio, "", book.id)
        val sync = ProgressSync(restored, username)
        sync.save(audio.id, BookKind.audio, Position(done = 0.12, value = 1.25))
        sync.synchronize(audio.id)
        assertEquals(1.25, sync.position(audio.id)?.value)
        assertTrue(sync.snapshot.pending.isEmpty())
        sync.reset(audio.id)
        sync.synchronize(audio.id)
        assertNull(sync.position(audio.id))
        assertEquals(true, sync.snapshot.positions[audio.id]?.reset)
        restored.logout()
        store.save(originalSession, key)
        val expired = AIOBooksClient(address, store, profile = username)
        assertFailsWith<ClientError.unauthorized> { expired.media(audio.id, 0) }
        assertNull(expired.username)
        expired.login(username, password)
        assertEquals(username, expired.validateSession().username)
        expired.logout()
    }
}
