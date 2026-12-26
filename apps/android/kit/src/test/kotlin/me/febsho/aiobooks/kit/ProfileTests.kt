package me.febsho.aiobooks.kit

import kotlin.test.*
import java.time.Instant
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.*
import okhttp3.*
import okhttp3.ResponseBody.Companion.toResponseBody
import okio.Buffer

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

    private fun client(store: SessionStore, answer: (Request, JSONObject) -> Triple<Int, String, String?>): AIOBooksClient {
        val config = OkHttpClient.Builder().addInterceptor { chain ->
            val request = chain.request()
            val buffer = Buffer()
            request.body?.writeTo(buffer)
            val (code, body, sid) = answer(request,
                if (buffer.size == 0L) emptyMap() else kitJson.parseToJsonElement(buffer.readUtf8()).jsonObject)
            Response.Builder().request(request).protocol(Protocol.HTTP_1_1).code(code).message("test")
                .body(body.toResponseBody()).apply { if (sid != null) header("Set-Cookie", "sid=$sid; Max-Age=600") }.build()
        }.build()
        return AIOBooksClient(ServerAddress(origin), store, config)
    }

    @Test fun renameKeepsCookieAndAccountNamespaceForProgress() = runBlocking {
        val store = MemorySessionStore()
        val key = "id:reader"
        val client = client(store) { request, data ->
            val reply = when (request.url.encodedPath) {
                "/Users/AuthenticateByName" -> Triple(200, """{"username":"Reader","profileKey":"$key"}""", "original")
                "/server" -> {
                    check(request.header("Cookie") == "sid=original")
                    when (data["action"]?.jsonPrimitive?.content) {
                        "rename" -> {
                            check(data["username"]?.jsonPrimitive?.content == "New Reader")
                            check(data["current"]?.jsonPrimitive?.content == "current password")
                        }
                        "password" -> check(data["password"]?.jsonPrimitive?.content == "new password")
                        else -> error("Unexpected action")
                    }
                    Triple(200, """{"me":"New Reader","host":false,"users":[],"pending":[],"profiles":[]}""", null)
                }
                "/progress" -> {
                    check(request.header("Cookie") == "sid=original")
                    Triple(200, """{"items":{},"now":100}""", null)
                }
                "/session" -> Triple(200, """{"username":"Renamed elsewhere","profileKey":"$key"}""", null)
                else -> error("Unexpected request")
            }
            reply
        }
        client.login("Reader", "current password")
        assertEquals(key, client.profileKey)
        assertEquals("New Reader", client.renameAccount("New Reader", "current password").me)
        assertFalse(client.changePassword("current password", "new password").host)
        assertEquals("New Reader", client.username)
        assertEquals("original", store.load("$origin\n$key")?.sid)
        assertNull(store.load("$origin\nNew Reader"))
        assertEquals("New Reader", AIOBooksClient(ServerAddress(origin), store, profile = key).username)
        assertEquals(100L, client.pullProgress(account = key).now)
        assertFailsWith<ClientError.sessionChanged> { client.pullProgress(account = "New Reader") }
        client.validateSession()
        assertEquals("Renamed elsewhere", store.load("$origin\n$key")?.username)
    }

    @Test fun registrationAndPendingLoginDoNotStoreAProfile() = runBlocking {
        val store = MemorySessionStore()
        val client = client(store) { request, data ->
            check(data[if (request.url.encodedPath == "/register") "username" else "Username"]?.jsonPrimitive?.content == "Pending")
            check(data[if (request.url.encodedPath == "/register") "password" else "Pw"]?.jsonPrimitive?.content == "a password")
            if (request.url.encodedPath != "/register") check(request.url.queryParameter("aio") == "1")
            when (request.url.encodedPath) {
                "/register" -> Triple(202, """{"ok":true,"status":"pending"}""", null)
                "/Users/AuthenticateByName" -> Triple(403, """{"error":"Awaiting approval","status":"pending"}""", null)
                else -> error("Unexpected request")
            }
        }
        assertEquals("pending", client.register("Pending", "a password").status)
        val pending = assertFailsWith<ClientError.http> { client.login("Pending", "a password") }
        assertEquals("pending", pending.accountStatus)
        assertNull(client.username)
        assertNull(store.load("$origin\nPending"))
    }

    @Test fun anExpiredProfileCannotBeReauthenticatedAsAnotherAccount() = runBlocking {
        val store = MemorySessionStore()
        val client = client(store) { _, _ ->
            Triple(200, """{"username":"Other","profileKey":"other-key"}""", "other-cookie")
        }
        assertFailsWith<ClientError.sessionChanged> {
            client.login("Other", "a password", expectedProfile = "reader-key")
        }
        assertNull(client.username)
        assertNull(store.load("$origin\nother-key"))
    }
}
