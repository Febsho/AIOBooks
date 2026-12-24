package me.febsho.aiobooks.kit

import kotlin.test.*
import kotlinx.coroutines.runBlocking
import okhttp3.*
import okhttp3.ResponseBody.Companion.toResponseBody
import okio.Buffer

class CoverTests {
    @Test fun serverArtworkWaitsForPendingResponseAndUsesManualChoiceEndpoint() = runBlocking {
        var requests = 0
        val transport = OkHttpClient.Builder().addInterceptor { chain ->
            val request = chain.request()
            val (code, body) = when (request.url.encodedPath) {
                "/media/book/cover" -> if (++requests == 1) 202 to "" else 200 to "artwork"
                "/library/series/series-book/covers" -> {
                    val buffer = Buffer()
                    request.body!!.writeTo(buffer)
                    if ("choose" in buffer.readUtf8()) 200 to """{"ok":true,"cover":"/library/series/series-book/cover"}"""
                    else 200 to """{"candidates":[{"id":"candidate","provider":"AniList","width":900,"height":1200,"cover":"/preview"}]}"""
                }
                else -> 404 to """{"error":"Unknown endpoint"}"""
            }
            Response.Builder().request(request).protocol(Protocol.HTTP_1_1).code(code).message("test")
                .header("Retry-After", "1").body(body.toResponseBody()).build()
        }.build()
        val client = AIOBooksClient(ServerAddress("https://books.example"), configuration = transport)
        assertEquals("artwork", client.serverCover("/media/book/cover").data.decodeToString())
        assertEquals(2, requests)
        val candidate = client.searchCovers("series-book", series = true).single()
        assertEquals("AniList", candidate.provider)
        assertTrue(client.chooseCover("series-book", candidate.id, series = true).ok)
    }
}
