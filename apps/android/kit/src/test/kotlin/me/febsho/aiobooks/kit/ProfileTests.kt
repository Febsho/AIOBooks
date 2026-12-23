package me.febsho.aiobooks.kit

import kotlin.test.*
import java.time.Instant

class ProfileTests {
    private val origin = "https://books.example"
    private fun stored(name: String) = StoredSession("sid-$name", name, Instant.now().plusSeconds(600))

    @Test fun profilesOnOneServerKeepSeparateSessions() {
        val store = MemorySessionStore()
        store.save(stored("anna"), "$origin\nanna")
        store.save(stored("ben"), "$origin\nben")
        val server = ServerAddress(origin)
        val anna = AIOBooksClient(server, store, profile = "anna")
        val ben = AIOBooksClient(server, store, profile = "ben")
        assertEquals("anna", anna.username)
        assertEquals("ben", ben.username)
    }

    @Test fun sessionFromBeforeProfilesMovesToItsOwnerOnly() {
        val store = MemorySessionStore()
        val server = ServerAddress(origin)
        val key = server.url.toString()
        val old = stored("anna")
        store.save(old, key)
        assertNull(AIOBooksClient(server, store, profile = "ben").storedUsername)
        assertEquals("anna", AIOBooksClient(server, store, profile = "anna").username)
        assertNull(store.load(key))
        assertEquals(old, store.load("$key\nanna"))
    }
}
