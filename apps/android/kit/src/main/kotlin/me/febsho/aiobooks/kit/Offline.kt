package me.febsho.aiobooks.kit

import java.io.*
import java.net.*
import java.nio.file.Files
import java.util.UUID
import kotlinx.coroutines.*
import kotlinx.serialization.Serializable
import okhttp3.HttpUrl
import okhttp3.Request
import okhttp3.Response

val Throwable.isConnectivityFailure: Boolean get() =
    this is SocketTimeoutException || this is SocketException || this is UnknownHostException || this is EOFException

internal fun String.isUUID() = length == 36 && runCatching { UUID.fromString(this).toString().equals(this, true) }.getOrDefault(false)

class OfflineFile(val path: String, root: File) {
    val titleID: String
    val url: File
    init {
        val parts = path.split('/')
        if (parts.size != 4 || parts[0] in listOf("", ".", "..") || parts[1] != "offline" ||
            !parts[2].isUUID() || !parts[3].startsWith("file-") || '\u0000' in path) throw ClientError.invalidResourceURL
        titleID = parts[2]
        url = File(root, path)
        if (!url.canonicalFile.toPath().startsWith(root.canonicalFile.toPath())) throw ClientError.invalidResourceURL
    }
    constructor(destination: File, root: File) : this(
        root.absoluteFile.toPath().normalize().relativize(destination.absoluteFile.toPath().normalize()).toString(), root)

    fun install(temporary: File, original: HttpUrl?, response: Response?) {
        if (url.parentFile?.exists() != true) return
        if (original == null || response == null) throw ClientError.invalidResponse
        val origin = original.newBuilder().encodedPath("/").query(null).build()
        ServerAddress(origin.toString()).resource(response.request.url.toString())
        if (response.code == 401) throw ClientError.unauthorized()
        if (response.code != 200) throw ClientError.http(response.code)
        if (!temporary.isFile || temporary.length() <= 0) throw ClientError.invalidResponse
        Files.move(temporary.toPath(), url.toPath())
    }
}

fun interface OfflineFileDownloader {
    suspend fun download(files: Map<File, Request>, progress: (Double) -> Unit)
}

class OfflineLibrary(account: File) {
    private val root = File(account, "offline")
    private val index = File(root, "library.json")
    var titles: Map<String, OfflineTitle> = emptyMap()
        private set
    var items: List<LibraryItem> = emptyList()
        private set

    init {
        Files.createDirectories(root.toPath())
        items = runCatching { index.readJson<List<LibraryItem>>() }.getOrDefault(emptyList())
        for (dir in root.listFiles() ?: throw IOException("Cannot list $root")) {
            if (!dir.name.isUUID() || Files.isSymbolicLink(dir.toPath())) continue
            val record = runCatching { File(dir, "manifest.json").readJson<OfflineTitle.Record>() }.getOrNull() ?: continue
            titles = titles + (record.item.id to OfflineTitle(dir, record))
            if (items.none { it.id == record.item.id }) items = items + record.item
        }
    }

    @Synchronized fun update(library: List<LibraryItem>) {
        val byID = library.distinctBy { it.id }.associateBy { it.id }
        for ((id, title) in titles)
            if (byID[id]?.files != title.item.files || byID[id]?.kind != title.item.kind) remove(id)
        index.writeJson(library)
        items = library.toList()
    }

    @Synchronized fun prepare(item: LibraryItem, options: ReaderOptions = ReaderOptions()): OfflineTitle {
        titles[item.id]?.let { return it }
        if (item.files.isEmpty()) throw ClientError.invalidResponse
        val dir = File(root, UUID.randomUUID().toString().uppercase())
        Files.createDirectory(dir.toPath())
        val title = OfflineTitle(dir, OfflineTitle.Record(item, options))
        title.persist()
        titles = titles + (item.id to title)
        return title
    }

    @Synchronized fun publish(title: OfflineTitle) {
        if (!title.complete || titles[title.item.id]?.directory != title.directory) throw CancellationException()
        title.persist()
        titles = titles + (title.item.id to title)
    }

    @Synchronized fun remove(id: String) {
        val title = titles[id] ?: return
        if (!title.directory.deleteRecursively()) throw IOException("Cannot remove ${title.directory}")
        titles = titles - id
    }
}

class OfflineTitle internal constructor(internal val directory: File, private val record: Record) {
    @Serializable internal data class Record(val item: LibraryItem, val options: ReaderOptions, val complete: Boolean = false)
    val identity get() = directory.name
    val item get() = record.item
    val options get() = record.options
    val complete get() = record.complete
    fun diskBytes(): Long = directory.listFiles().orEmpty().filter { it.isFile }.sumOf { it.length() }
    val downloadedAt get() = File(directory, "manifest.json").lastModified()
    internal fun persist() = File(directory, "manifest.json").writeJson(record)
    private val timelineURL get() = File(directory, "timeline.json")
    private fun suffix(file: Int) = item.files[file].let { part ->
        part.ext.ifEmpty { File(part.name).extension }.lowercase().filter { it.isLetterOrDigit() }
    }
    private fun resourceURL(file: Int) = File(directory, "file-$file.${suffix(file)}")
    private fun exportOnly(file: Int) = suffix(file) in listOf("azw", "azw3", "cbr")
    private fun pageURL(file: Int, page: Int) = File(directory, "$file-$page.json")
    private fun contentsURL(file: Int) = File(directory, "contents-$file.json")
    suspend fun contents(file: Int): ReaderChapters? = withContext(Dispatchers.IO) {
        if (!complete || file !in item.files.indices) return@withContext null
        runCatching { contentsURL(file).readJson<ReaderChapters>() }.getOrNull()
    }
    fun original(file: Int) = if (complete && file in item.files.indices && exportOnly(file)) resourceURL(file) else null
    fun audio(file: Int) = if (complete && item.kind == BookKind.audio && file in item.files.indices) resourceURL(file) else null
    fun timeline(): TimelineResponse {
        if (!complete) throw ClientError.invalidResponse
        return timelineURL.readJson()
    }
    suspend fun page(file: Int, page: Int): ReaderPage = withContext(Dispatchers.IO) {
        if (!complete) throw ClientError.invalidResponse
        pageURL(file, page).readJson<ReaderPage>()
    }
    suspend fun cacheContents(file: Int, chapters: ReaderChapters) = withContext(Dispatchers.IO) {
        if (complete && file in item.files.indices && directory.isDirectory) contentsURL(file).writeJson(chapters)
    }
    private val wholeFiles get() = item.files.indices.filter { item.kind == BookKind.audio || exportOnly(it) }
    val hasRenderedPages get() = wholeFiles.size < item.files.size

    suspend fun transfer(client: AIOBooksClient, downloader: OfflineFileDownloader? = null,
                         progress: suspend (Double) -> Unit): OfflineTitle = withContext(Dispatchers.IO) {
        ensureActive()
        if (item.kind == BookKind.audio && !timelineURL.exists()) {
            val timeline = client.timeline(item.id)
            if (timeline.tracks.size != item.files.size) throw ClientError.invalidResponse
            timelineURL.writeJson(timeline)
        }
        val total = item.files.size.toDouble()
        val files = wholeFiles
        if (downloader != null && files.isNotEmpty()) {
            val paths = files.associate { resourceURL(it) to endpoint("media", item.id, it.toString()) }
            client.downloadFiles(paths, downloader) { launch { progress(it * files.size / total) } }
            ensureActive()
            if (paths.keys.any { !it.isFile }) throw ClientError.invalidResponse
        } else {
            for ((index, file) in files.withIndex()) {
                ensureActive()
                val url = resourceURL(file)
                if (!url.exists()) {
                    val temp = File(directory, "part")
                    Files.deleteIfExists(temp.toPath())
                    try {
                        val response = client.downloadResource(endpoint("media", item.id, file.toString()), temp) { fraction ->
                            launch { progress((index + fraction) / total) }
                        }
                        if (response.code != 200 || temp.length() == 0L) throw ClientError.invalidResponse
                        Files.move(temp.toPath(), url.toPath())
                    } finally { temp.delete() }
                }
                progress((index + 1) / total)
            }
        }
        var finished = files.size
        for (file in item.files.indices) {
            if (item.kind == BookKind.audio || exportOnly(file)) continue
            var count = 1
            var index = 0
            while (index < count) {
                ensureActive()
                val url = pageURL(file, index)
                if (index == 0 || !url.exists()) {
                    val cached = runCatching { url.readJson<ReaderPage>() }.getOrNull()
                    val page = cached ?: client.readerPage(item.id, file, index, options)
                    if (page.count !in 1..100000 || index != 0 && page.count != count ||
                        page.image.isNotEmpty() && page.inlineImage == null) throw ClientError.invalidResponse
                    count = page.count
                    if (cached == null) url.writeJson(page)
                }
                index++
                progress((finished + index.toDouble() / count) / total)
            }
            finished++
        }
        ensureActive()
        OfflineTitle(directory, record.copy(complete = true))
    }
}
