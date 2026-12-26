package me.febsho.aiobooks.kit

import kotlinx.coroutines.delay
import kotlinx.serialization.Serializable

@Serializable
data class CoverCandidate(val id: String, val provider: String, val width: Int, val height: Int, val cover: String)

@Serializable
private data class CoverSearch(val candidates: List<CoverCandidate> = emptyList())

private fun coverChoices(id: String, series: Boolean) =
    if (series) endpoint("library", "series", id, "covers") else endpoint("library", id, "covers")

private suspend fun AIOBooksClient.waitForArtwork(request: suspend () -> ResourceResponse): ResourceResponse {
    val started = revision
    repeat(18) { attempt ->
        if (started != revision) throw ClientError.sessionChanged
        val result = request()
        if (result.response.code != 202) return result
        if (attempt < 17) {
            val seconds = result.response.header("Retry-After")?.toLongOrNull()?.coerceIn(1, 60) ?: 2
            delay(seconds * 1000)
        }
    }
    throw ClientError.previewTimedOut
}

suspend fun AIOBooksClient.serverCover(path: String): ResourceResponse = waitForArtwork { resource(path) }

suspend fun AIOBooksClient.searchCovers(id: String, series: Boolean = false): List<CoverCandidate> =
    decode<CoverSearch>(waitForArtwork {
        execute(makeRequest(coverChoices(id, series), fields("action" to "search")))
    }.data).candidates

suspend fun AIOBooksClient.chooseCover(id: String, candidate: String?, series: Boolean = false): Success =
    post(coverChoices(id, series), fields("action" to if (candidate == null) "reset" else "choose",
        "candidate" to candidate))

suspend fun AIOBooksClient.chooseSeriesMemberCover(id: String, item: String): Success =
    post(coverChoices(id, true), fields("action" to "member", "item" to item))

suspend fun AIOBooksClient.uploadSeriesCover(id: String, image: String): Success =
    post(coverChoices(id, true), fields("action" to "upload", "image" to image))
