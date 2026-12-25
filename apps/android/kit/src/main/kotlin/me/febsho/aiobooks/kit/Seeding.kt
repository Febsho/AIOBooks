package me.febsho.aiobooks.kit

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.MultipartBody
import okhttp3.RequestBody.Companion.toRequestBody

@Serializable
data class Torrent(val hash: String, val name: String, val state: String = "", val progress: Double = 0.0,
                   val upspeed: Long = 0, @SerialName("completion_on") val completedOn: Long = 0,
                   @SerialName("seeding_time") val seedingTime: Long = 0) {
    val done get() = completedOn > 0
    val paused get() = state == "stoppedDL" || state == "stoppedUP"
    val stateName get() = when (state) {
        "downloading", "forcedDL" -> "Downloading"
        "metaDL" -> "Reading metadata"
        "stalledDL" -> "Waiting for seeders"
        "uploading", "forcedUP" -> "Uploading"
        "stalledUP" -> "Seeding · nobody is downloading"
        "stoppedDL", "stoppedUP" -> "Paused"
        "queuedDL", "queuedUP" -> "Queued"
        "checkingDL", "checkingUP" -> "Checking"
        "moving" -> "Moving"
        "error" -> "Error"
        "missingFiles" -> "Files are missing"
        else -> state
    }
}

@Serializable
data class TorrentList(val torrents: List<Torrent> = emptyList())

@Serializable
data class SeedResult(val ok: Boolean = false)

private const val MAX_TORRENT = 32 shl 20

suspend fun AIOBooksClient.torrents(): List<Torrent> =
    post<TorrentList>("/seed", buildJsonObject { put("action", "list") }).torrents

/** [action] is pause, resume or delete. */
suspend fun AIOBooksClient.torrentAction(action: String, hash: String) {
    post<SeedResult>("/seed", buildJsonObject { put("action", action); put("hash", hash) })
}

suspend fun AIOBooksClient.addMagnet(link: String) {
    post<SeedResult>("/seed", buildJsonObject { put("action", "add-magnet"); put("url", link) })
}

suspend fun AIOBooksClient.addTorrentFile(name: String, data: ByteArray) {
    if (data.size > MAX_TORRENT) throw ClientError.bodyTooLarge
    val body = MultipartBody.Builder().setType(MultipartBody.FORM)
        .addFormDataPart("torrent", name, data.toRequestBody("application/x-bittorrent".toMediaType()))
        .build()
    execute(makeRequest("/seed/upload").newBuilder().post(body).build())
}
