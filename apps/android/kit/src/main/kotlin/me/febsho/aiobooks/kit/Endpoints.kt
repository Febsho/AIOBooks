package me.febsho.aiobooks.kit

import java.io.IOException
import java.time.ZonedDateTime
import java.time.format.DateTimeFormatter
import kotlin.time.Duration
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.*
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.*
import okhttp3.Request

enum class WebAsset(val rawValue: String) {
    mediaStyles("media.css"), mediaScript("media.js"), pageTurnScript("pageturn.js"), settingsScript("settings.js")
}
enum class RecommendationPrompt {
    favorite, surprise, escape, starter;
    val rawValue get() = name
}
enum class JobAction {
    cancel, delete, dismiss;
    val rawValue get() = name
}
enum class AidokuAction {
    remove, login, logout, reset, update;
    val rawValue get() = name
}
enum class SyncService {
    audiobookshelf, bookorbit;
    val rawValue get() = name
}
enum class TrackerService {
    anilist, hardcover;
    val rawValue get() = name
}
enum class ConnectionAction {
    test, save;
    val rawValue get() = name
}
enum class ConnectionType {
    torbox, indexer, prowlarr, hydra, server;
    val rawValue get() = name
}

@Serializable
data class ServerAccounts(
    val users: List<String> = emptyList(),
    val me: String = "",
    val host: Boolean = false,
    val profiles: List<ServerProfile> = emptyList(),
    val pending: List<PendingRegistration> = emptyList(),
    val status: ServerStatus? = null,
)

@Serializable
data class ServerSpace(val name: String = "", val total: Long = 0, val used: Long = 0, val free: Long = 0)

@Serializable
data class ServerStatus(val disks: List<ServerSpace> = emptyList(), val memory: ServerSpace? = null,
                        val load: Double? = null, val cpus: Int = 0, val uptime: Long? = null)

@Serializable
data class ServerProfile(val name: String, val host: Boolean = false, val shared: Boolean = false,
                         val admin: Boolean = false)

@Serializable
data class PendingRegistration(val name: String)

@Serializable
data class Registration(val status: String = "")

@Serializable
data class ReaderOptions(
    val inline: Boolean = true, val width: Int? = null, val layout: String? = null,
    val ocr: Boolean = false, val language: String? = null
) {
    internal fun query(image: Boolean) = buildList {
        width?.let { add("w" to it.toString()) }
        layout?.let { add("layout" to it) }
        if (!image) {
            if (inline) add("inline" to "1")
            if (ocr) add("ocr" to "1")
            language?.let { add("lang" to it) }
        }
    }
}

data class ReleaseSelection(
    val id: String, val catalogID: String? = null, val language: String? = null, val book: JSONObject? = null,
    val another: Boolean = false
) {
    internal val body get() = fields("id" to id, "catalogId" to catalogID, "lang" to language, "book" to book?.let(::JsonObject), "another" to true.takeIf { another })
}

internal fun fields(vararg values: Pair<String, Any?>): JSONObject = buildJsonObject {
    for ((name, value) in values) when (value) {
        null -> continue
        is String -> put(name, value)
        is Boolean -> put(name, value)
        is Number -> put(name, value)
        is JsonElement -> put(name, value)
        is BookKind -> put(name, value.rawValue)
        is Enum<*> -> put(name, value.name)
        else -> error("Unsupported field $name")
    }
}

private fun escape(text: String, query: Boolean = false) = buildString {
    for (byte in text.encodeToByteArray()) {
        val n = byte.toInt() and 255
        val c = n.toChar()
        if (n < 128 && (c.isLetterOrDigit() || c in "-_~" || query && c in ".!$'()*,/:;?@")) append(c)
        else append("%" + n.toString(16).uppercase().padStart(2, '0'))
    }
}

internal fun endpoint(vararg segments: String, query: List<Pair<String, String>> = emptyList()): String {
    val path = segments.joinToString("/", prefix = "/") { escape(it) }
    return if (query.isEmpty()) path else path + query.joinToString("&", prefix = "?") {
        escape(it.first, true) + "=" + escape(it.second, true)
    }
}

suspend fun AIOBooksClient.coverPreview(key: Int, attempts: Int = 18): ResourceResponse {
    val started = revision
    for (attempt in 0 until attempts) {
        if (revision != started) throw ClientError.sessionChanged
        val result = resource("/cover/$key")
        if (result.response.code != 202) return result
        if (attempt + 1 == attempts) break
        val retry = result.response.header("Retry-After")?.let {
            it.toDoubleOrNull() ?: runCatching {
                (ZonedDateTime.parse(it, DateTimeFormatter.RFC_1123_DATE_TIME).toInstant().toEpochMilli() -
                    System.currentTimeMillis()) / 1000.0
            }.getOrNull()
        }
        val fallback = minOf(3.0, 0.35 * (1 shl minOf(attempt, 4)))
        delay((retry?.takeIf { it.isFinite() }?.coerceIn(0.0, 60.0) ?: fallback).seconds)
    }
    throw ClientError.previewTimedOut
}

suspend fun AIOBooksClient.pollJobs(every: Duration = 2.seconds, receive: suspend (JobsResponse) -> Unit) {
    val started = revision
    while (revision == started) {
        currentCoroutineContext().ensureActive()
        val update = try { jobs() } catch (_: IOException) { null } catch (e: ClientError.http) {
            if (e.status != 429 && e.status !in 500..599) throw e
            null
        }
        if (update != null) receive(update)
        delay(maxOf(50L, every.inWholeMilliseconds))
    }
    throw ClientError.sessionChanged
}

suspend fun AIOBooksClient.homePage(): ResourceResponse =
    resource("/")

suspend fun AIOBooksClient.webAsset(asset: WebAsset): ResourceResponse =
    resource("/static/" + asset.rawValue)

suspend fun AIOBooksClient.catalog(kind: BookKind? = null, query: String? = null): CatalogResponse =
    post("/catalog", fields("kind" to kind, "q" to query))

suspend fun AIOBooksClient.detail(id: String): BookDetail =
    post("/detail", fields("id" to id))

/** The own profile picture as base64; empty without one. `action` is null to read, "set" or "clear". */
suspend fun AIOBooksClient.avatar(action: String? = null, image: String? = null): AvatarResponse =
    post("/profile/avatar", fields("action" to action, "image" to image))

suspend fun AIOBooksClient.ratings(ids: List<String> = emptyList()): RatingsResponse =
    post("/ratings", fields("ids" to JsonArray(ids.map { JsonPrimitive(it) })))

suspend fun AIOBooksClient.recommendations(kind: BookKind, prompt: RecommendationPrompt? = null, id: String? = null): RecommendationsResponse =
    post("/recommendations", fields("kind" to kind, "prompt" to prompt, "id" to id))

suspend fun AIOBooksClient.artwork(url: String): ResourceResponse =
    resource(endpoint("artwork", query = listOf("url" to url)))

suspend fun AIOBooksClient.search(query: String, kind: BookKind? = null, language: String? = null, catalogID: String? = null,
    chapters: String? = null, fallback: String? = null): SearchResponse =
    post("/search", fields("q" to query, "kind" to kind, "lang" to language, "catalogId" to catalogID, "chapters" to chapters, "fallbackLang" to fallback))

suspend fun AIOBooksClient.chapterList(id: String): ChapterNumbers =
    post("/chapterlist", fields("id" to id))

suspend fun AIOBooksClient.chapters(id: String, language: String? = null, offset: Int? = null, sourceID: String? = null, selection: String? = null,
    menu: Boolean? = null): ChaptersResponse =
    post("/chapters", fields("id" to id, "lang" to language, "sourceId" to sourceID, "chapters" to selection, "offset" to offset, "menu" to menu))

suspend fun AIOBooksClient.aidokuSources(): AidokuState =
    post("/aidoku", fields("action" to "list"))

suspend fun AIOBooksClient.aidokuIndex(index: String): AidokuIndex =
    post("/aidoku", fields("action" to "index", "index" to index))

suspend fun AIOBooksClient.connectAidoku(adapter: String, index: String, series: String? = null): AidokuState =
    post("/aidoku", fields("action" to "connect", "adapter" to adapter, "index" to index, "series" to series))

suspend fun AIOBooksClient.aidoku(action: AidokuAction, id: String, username: String? = null, password: String? = null): AidokuState =
    post("/aidoku", fields("action" to action, "id" to id, "username" to username, "password" to password))

suspend fun AIOBooksClient.reviewDownload(selection: ReleaseSelection): DownloadReview =
    post("/download/review", selection.body)

suspend fun AIOBooksClient.startDownload(selection: ReleaseSelection, reviewID: String, allowFallback: Boolean = false, stream: Boolean = false): DownloadJob =
    post("/download", selection.body + fields("reviewId" to reviewID, "allowFallback" to allowFallback, "stream" to stream))

suspend fun AIOBooksClient.play(catalogId: String, kind: BookKind, language: String, fallback: String = "", repick: Boolean = false): PlayResponse =
    post("/play", fields("catalogId" to catalogId, "kind" to kind, "lang" to language, "fallbackLang" to fallback, "repick" to true.takeIf { repick }))

suspend fun AIOBooksClient.libraryCatalog(itemId: String, language: String? = null, fallback: String? = null): BookDetail =
    post("/library/catalog", fields("id" to itemId, "lang" to language, "fallbackLang" to fallback))

suspend fun AIOBooksClient.admin(path: String, body: JSONObject = JsonObject(emptyMap())): JsonObject =
    post("/admin/$path", body)

suspend fun AIOBooksClient.jobs(): JobsResponse =
    post("/jobs")

suspend fun AIOBooksClient.job(id: String, action: JobAction): Success =
    post("/job", fields("id" to id, "action" to action))

suspend fun AIOBooksClient.library(kind: BookKind? = null, query: String? = null): LibraryResponse =
    post("/library", fields("kind" to kind, "q" to query))

suspend fun AIOBooksClient.libraryCover(itemID: String): ResourceResponse =
    resource(endpoint("media", itemID, "cover"))

fun AIOBooksClient.mediaRequest(itemID: String, file: Int, range: String? = null): Request =
    resourceRequest(endpoint("media", itemID, file.toString()), range)

suspend fun AIOBooksClient.media(itemID: String, file: Int, range: String? = null, ifNoneMatch: String? = null, ifModifiedSince: String? = null): ResourceResponse =
    resource(endpoint("media", itemID, file.toString()), range, ifNoneMatch, ifModifiedSince)

suspend fun AIOBooksClient.timeline(itemID: String): TimelineResponse =
    decode(resource(endpoint("timeline", itemID)).data)

suspend fun AIOBooksClient.readerPage(itemID: String, file: Int, page: Int, options: ReaderOptions = ReaderOptions()): ReaderPage =
    decode(resource(endpoint("reader", itemID, file.toString(), page.toString(), query = options.query(false))).data)

suspend fun AIOBooksClient.readerImage(itemID: String, file: Int, page: Int, options: ReaderOptions = ReaderOptions()): ResourceResponse =
    resource(endpoint("reader", itemID, file.toString(), page.toString(), "image", query = options.query(true)))

suspend fun AIOBooksClient.readMetadata(itemID: String): MetadataResponse =
    post(endpoint("library", itemID, "metadata"), fields("action" to "read"))

suspend fun AIOBooksClient.lookupMetadata(itemID: String, provider: String, query: String, kind: BookKind? = null): MetadataLookup =
    post(endpoint("library", itemID, "metadata"), fields("action" to "lookup", "provider" to provider, "query" to query, "kind" to kind))

suspend fun AIOBooksClient.saveMetadata(itemID: String, changes: Metadata, cover: String? = null): Success =
    post(endpoint("library", itemID, "metadata"), fields("action" to "save", "cover" to cover, "changes" to kitJson.encodeToJsonElement(changes)))

suspend fun AIOBooksClient.deleteLibraryItem(id: String): Success =
    post(endpoint("library", id, "delete"))

suspend fun AIOBooksClient.saveProgress(itemID: String, position: Position): ProgressWrite =
    writeProgress(itemID, position, false)

suspend fun AIOBooksClient.resetProgress(itemID: String, at: Long? = null): ProgressWrite =
    writeProgress(itemID, at?.let { Position(at = it) }, true)

suspend fun AIOBooksClient.syncStatus(): SyncOverview =
    post("/progress", fields("action" to "status"))

suspend fun AIOBooksClient.connectSync(service: SyncService, url: String, token: String? = null, username: String? = null, password: String? = null): SyncOverview =
    post("/progress", fields("action" to "connect", "service" to service, "url" to url, "token" to token, "username" to username, "password" to password))

suspend fun AIOBooksClient.disconnectSync(service: SyncService): SyncOverview =
    post("/progress", fields("action" to "disconnect", "service" to service))

suspend fun AIOBooksClient.syncNow(): SyncOverview =
    post("/progress", fields("action" to "syncnow"))

suspend fun AIOBooksClient.trackingStatus(): TrackingOverview =
    post("/tracking", fields("action" to "status"))

suspend fun AIOBooksClient.connectTracker(service: TrackerService, token: String): TrackingOverview =
    post("/tracking", fields("action" to "connect", "service" to service, "token" to token))

suspend fun AIOBooksClient.disconnectTracker(service: TrackerService): TrackingOverview =
    post("/tracking", fields("action" to "disconnect", "service" to service))

suspend fun AIOBooksClient.trackerList(service: TrackerService): TrackerEntries =
    post("/tracking", fields("action" to "list", "service" to service))

suspend fun AIOBooksClient.trackerSearch(service: TrackerService, query: String, itemID: String? = null): TrackerMatches =
    post("/tracking", fields("action" to "search", "service" to service, "query" to query, "item" to itemID))

suspend fun AIOBooksClient.linkTracker(service: TrackerService, itemID: String, id: Int, title: String): TrackingOverview =
    post("/tracking", fields("action" to "link", "service" to service, "item" to itemID, "title" to title, "id" to id))

suspend fun AIOBooksClient.syncTracking(itemID: String, title: String, author: String? = null, kind: BookKind? = null, file: String? = null,
    files: Int? = null, done: Double? = null, fileDone: Boolean? = null): TrackingOverview =
    post("/tracking", fields("action" to "sync", "item" to JsonObject(fields(
        "id" to itemID, "title" to title, "author" to author, "kind" to kind, "file" to file,
        "files" to files, "done" to done, "fileDone" to fileDone))))

suspend fun AIOBooksClient.connections(): ConnectionsOverview =
    post("/connections")

suspend fun AIOBooksClient.resetConnections(): Success =
    post("/connections", fields("action" to "reset"))

suspend fun AIOBooksClient.removeConnection(id: String): Success =
    post("/connections", fields("action" to "remove", "id" to id))

suspend fun AIOBooksClient.configureConnection(action: ConnectionAction, type: ConnectionType, id: String? = null, key: String? = null,
    name: String? = null, url: String? = null, host: String? = null, username: String? = null,
    port: Int? = null, priority: Int? = null, connections: Int? = null): Success =
    post("/connections", fields("action" to action, "type" to type, "id" to id,
        "key" to key, "name" to name, "url" to url, "host" to host, "username" to username,
        "port" to port, "priority" to priority, "connections" to connections))

internal suspend fun AIOBooksClient.writeProgress(itemID: String, position: Position?, reset: Boolean, account: String? = null): ProgressWrite =
    post("/progress", fields("action" to if (reset) "reset" else "save", "item" to itemID,
        "at" to if (reset) position?.at else null,
        "record" to if (reset) null else position?.let { kitJson.encodeToJsonElement(it) }), account)

suspend fun AIOBooksClient.pullProgress(itemID: String? = null, account: String? = null): ProgressPull =
    post("/progress", fields("action" to "pull", "item" to itemID), account)

suspend fun AIOBooksClient.accounts(): ServerAccounts =
    post("/server", fields("action" to "load"))

suspend fun AIOBooksClient.changePassword(current: String, password: String): ServerAccounts =
    post("/server", fields("action" to "password", "current" to current, "password" to password))

suspend fun AIOBooksClient.reviewRegistration(username: String, approve: Boolean): ServerAccounts =
    post("/server", fields("action" to if (approve) "approve" else "reject", "username" to username))

suspend fun AIOBooksClient.setAdmin(username: String, admin: Boolean): ServerAccounts =
    post("/server", fields("action" to "admin", "username" to username, "admin" to admin))

suspend fun AIOBooksClient.shareConnections(username: String, shared: Boolean): ServerAccounts =
    post("/server", fields("action" to "share", "username" to username, "share" to shared))

suspend fun AIOBooksClient.addAccount(username: String, password: String): ServerAccounts =
    post("/server", fields("action" to "adduser", "username" to username, "password" to password))
