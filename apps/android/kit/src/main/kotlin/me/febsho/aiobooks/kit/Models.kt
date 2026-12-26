package me.febsho.aiobooks.kit

import kotlinx.serialization.ExperimentalSerializationApi
import kotlinx.serialization.KeepGeneratedSerializer
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonObject

@Serializable
data class UserSession(
    val username: String = "",
    val profileKey: String? = null,
    val host: Boolean = false,
) {
    val accountKey get() = profileKey ?: username
}

@Serializable
data class Success(
    val ok: Boolean = false,
)

@Serializable
data class Rating(
    val provider: String = "",
    val average: Double? = null,
    val count: Int = 0,
    val url: String = "",
    val scope: String = "",
    val title: String? = null,
    val narrators: String? = null,
)

@OptIn(ExperimentalSerializationApi::class)
@KeepGeneratedSerializer
@Serializable(with = CatalogBookSerializer::class)
data class Book(
    val id: String = "",
    val kind: BookKind = BookKind(""),
    val title: String = "",
    val author: String = "",
    val cover: String = "",
    val year: JSONValue? = null,
    val description: String = "",
    val catalogLang: String = "",
    val coverEdition: String? = null,
    val coverIsbns: List<String> = emptyList(),
    val subjects: List<String> = emptyList(),
    val rating: Rating? = null,
    val metadata: JSONObject = emptyMap(),
    val metadataSource: String? = null,
    val seriesUrl: String? = null,
    val aliases: List<String> = emptyList(),
    val localizedTitles: Map<String, List<String>> = emptyMap(),
    val short: String = "",
    val lang: String = "",
    val genres: List<String> = emptyList(),
    @SerialName("_catalogFields") internal val catalogFields: JsonObject = JsonObject(emptyMap()),
) {
    val displayTitle get() = short.ifBlank { title }
}

@Serializable
data class CatalogGroup(
    val title: String = "",
    val items: List<Book> = emptyList(),
)

@Serializable
data class CatalogResponse(
    val groups: List<CatalogGroup> = emptyList(),
)

@Serializable
data class BookDetail(
    val book: Book? = null,
)

@Serializable
data class RatingsResponse(
    val ratings: Map<String, Rating?> = emptyMap(),
)

@Serializable
data class Recommendation(
    val prompt: String = "",
    val id: String = "",
    val count: Int = 0,
    val mine: Boolean = false,
)

@Serializable
data class RecommendationsResponse(
    val picks: List<Recommendation> = emptyList(),
)

@Serializable
data class Match(
    val status: String = "",
    val issues: List<String> = emptyList(),
    val score: Double? = null,
    val sourceYears: List<String> = emptyList(),
)

@Serializable
data class Release(
    val id: String = "",
    val kind: BookKind = BookKind(""),
    val title: String = "",
    val size: Long = 0,
    val source: String = "",
    val lang: String? = null,
    val assumed: Boolean? = null,
    val author: String? = null,
    val cover: String? = null,
    val previewFiles: List<String>? = null,
    val fileCount: Int? = null,
    val declared: String? = null,
    val sourceAuthor: String? = null,
    val sourceYear: String? = null,
    val edition: Metadata? = null,
    val chapterNumber: String? = null,
    val match: Match? = null,
    val label: String? = null,
    val group: String? = null,
    val pages: Int? = null,
    /** The release in plain words, written by the server. */
    val display: ReleaseDisplay? = null,
)

@Serializable
data class ReleaseDisplay(val name: String = "", val description: String = "", val source: String = "")

@Serializable
data class Orbit(
    val orbit: Int = 0,
    val title: String = "",
    val source: String = "",
    val kind: BookKind = BookKind(""),
    val lang: String = "",
    val author: String = "",
    val size: Long = 0,
    val chapterNumber: String? = null,
    val match: Match? = null,
)

@Serializable
data class SearchResponse(
    val results: List<SearchResult> = emptyList(),
    val books: List<Book> = emptyList(),
    val warnings: List<String> = emptyList(),
    val searched: Int = 0,
)

@Serializable
data class ChapterNumbers(
    val numbers: List<String> = emptyList(),
)

@Serializable
data class ChapterMenu(
    val chapterNumber: String = "",
    val label: String = "",
    val group: String = "",
    val source: String = "",
)

@Serializable
data class ChaptersResponse(
    val rows: List<ChapterRow> = emptyList(),
    val more: Boolean = false,
    val warnings: List<String> = emptyList(),
    val configured: Boolean = false,
)

@Serializable
data class AidokuEntry(
    val id: String = "",
    val adapter: String = "",
    val index: String = "",
    val name: String = "",
    val series: String? = null,
    val languages: List<String>? = null,
)

@Serializable
data class AidokuState(
    val entries: List<AidokuEntry> = emptyList(),
    val index: String = "",
)

@Serializable
data class AidokuIndex(
    val sources: Map<String, String> = emptyMap(),
)

@Serializable
data class ReviewField(
    val field: String = "",
    val requested: JSONValue? = null,
    val release: JSONValue? = null,
    val verdict: String = "",
)

@Serializable
data class DownloadReview(
    val reviewId: String = "",
    val fields: List<ReviewField> = emptyList(),
    val saveAs: String = "",
    val files: List<String> = emptyList(),
    val fileCount: Int? = null,
    val source: String = "",
)

@Serializable
data class DownloadJob(
    val ok: Boolean = false,
    val jobId: String = "",
    val itemId: String = "",
)

@Serializable
data class PlayResponse(
    val ok: Boolean = false,
    val itemId: String = "",
    val jobId: String = "",
    val pick: Boolean = false,
    val message: String = "",
)

@Serializable
data class Job(
    val id: String = "",
    val active: Boolean = false,
    val title: String = "",
    val kind: BookKind = BookKind(""),
    val progress: Double? = null,
    val detail: String = "",
    val status: String = "",
    val committed: Boolean? = null,
    val itemId: String = "",
    val fallback: String = "",
    val ino: Long? = null,
    val cancel: Boolean? = null,
)

@Serializable
data class JobsResponse(
    val jobs: List<Job> = emptyList(),
)

@Serializable
data class LibraryFile(
    val name: String = "",
    val url: String = "",
    val ext: String = "",
)

@Serializable
data class LibraryItem(
    val id: String = "",
    val folder: String = "",
    val title: String = "",
    val author: String = "",
    val kind: BookKind = BookKind(""),
    val added: Long = 0,
    @Serializable(with = LibraryFacetsSerializer::class) val facets: Metadata = emptyMap(),
    val cover: String = "",
    val files: List<LibraryFile> = emptyList(),
    val language: String? = null,
    val version: String? = null,
    val chapter: MangaChapter? = null,
    val progress: Position? = null,
    val catalogId: String? = null,
    val stream: Boolean = false,
)

@Serializable
data class LibraryResponse(
    val items: List<LibraryItem> = emptyList(),
    val series: List<MangaSeries> = emptyList(),
)

@Serializable
data class AudioChapter(
    val start: Double = 0.0,
    val title: String = "",
)

@Serializable
data class AudioTrack(
    val duration: Double = 0.0,
    val chapters: List<AudioChapter> = emptyList(),
)

@Serializable
data class TimelineResponse(
    val tracks: List<AudioTrack?> = emptyList(),
)

@Serializable
data class ReaderPage(
    val count: Int = 0,
    val image: String = "",
    val text: String = "",
)

@Serializable
data class MetadataResponse(
    val values: Metadata = emptyMap(),
)

@Serializable
data class MetadataMatch(
    val values: Metadata = emptyMap(),
    val cover: String = "",
    val provider: String = "",
)

@Serializable
data class MetadataLookup(
    val rows: List<MetadataMatch> = emptyList(),
)

@Serializable
data class Position(
    val at: Long = 0,
    val done: Double = 0.0,
    val file: Int = 0,
    val fileDone: Boolean? = null,
    val value: Double? = null,
    val left: Double? = null,
    val count: Int? = null,
    val reset: Boolean? = null,
    val source: String? = null,
)

@Serializable
data class ProgressWrite(
    val ok: Boolean = false,
    val newer: Position? = null,
)

@Serializable
data class ProgressPull(
    val items: Map<String, Position> = emptyMap(),
    val now: Long = 0,
)

@Serializable
data class SyncStatus(
    val ok: Boolean = false,
    val at: Long = 0,
    val matched: Int? = null,
    val error: String? = null,
)

@Serializable
data class ServiceState(
    val connected: Boolean = false,
    val url: String = "",
    val name: String = "",
    val signin: Boolean = false,
    val status: SyncStatus? = null,
)

@Serializable
data class SyncOverview(
    val serverKey: Boolean = false,
    val services: Map<String, ServiceState> = emptyMap(),
)

@Serializable
data class TrackerResult(
    val ok: Boolean = false,
    val state: String = "",
    val match: String = "",
)

@Serializable
data class TrackerLog(
    val id: String = "",
    val title: String = "",
    val author: String = "",
    val kind: BookKind = BookKind(""),
    val at: Double = 0.0,
    val services: Map<String, TrackerResult> = emptyMap(),
)

@Serializable
data class TrackingOverview(
    val accounts: Map<String, String> = emptyMap(),
    val log: List<TrackerLog> = emptyList(),
    val results: Map<String, TrackerResult>? = null,
)

@Serializable
data class TrackerEntry(
    val id: Int = 0,
    val title: String = "",
    @Serializable(with = CompactStrings::class)
    val names: List<String> = emptyList(),
    @Serializable(with = CompactStrings::class)
    val authors: List<String> = emptyList(),
    val cover: String = "",
    val url: String = "",
    val status: String = "",
    val progress: String = "",
    val percent: Double? = null,
    val next: Int? = null,
    val kinds: List<BookKind> = emptyList(),
    val service: String = "",
    val local: List<String> = emptyList(),
)

@Serializable
data class TrackerEntries(
    val entries: List<TrackerEntry> = emptyList(),
)

@Serializable
data class TrackerMatch(
    val id: Int = 0,
    val title: String = "",
    val detail: String = "",
)

@Serializable
data class TrackerMatches(
    val found: List<TrackerMatch> = emptyList(),
)

@Serializable
data class UsenetServer(
    val host: String = "",
    val port: JSONValue? = null,
    val name: String = "",
    val priority: Int = 0,
    val username: String = "",
    val connections: JSONValue? = null,
)

@Serializable
data class ConnectionSource(
    val id: String = "",
    val name: String = "",
    val url: String = "",
    val type: String = "",
)

@Serializable
data class BuiltinSource(
    val id: Int = 0,
    val name: String = "",
    val url: String = "",
    val host: String = "",
)

@Serializable
data class ConnectionsOverview(
    val warnings: List<String> = emptyList(),
    val presets: Map<String, String> = emptyMap(),
    val servers: Map<String, String> = emptyMap(),
    val active: List<UsenetServer> = emptyList(),
    val sources: List<ConnectionSource> = emptyList(),
    val custom: Boolean = false,
    val builtins: List<BuiltinSource> = emptyList(),
)


@Serializable
data class AvatarResponse(val image: String = "")
