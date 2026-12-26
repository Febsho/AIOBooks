package me.febsho.aiobooks.core

import android.graphics.ImageDecoder
import android.util.AtomicFile
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.*
import java.io.File
import java.nio.ByteBuffer
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException
import kotlinx.coroutines.*
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.serialization.Serializable
import me.febsho.aiobooks.design.CoverView
import me.febsho.aiobooks.kit.*
import okhttp3.*
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull

internal fun File.atomicWrite(bytes: ByteArray) {
    val file = AtomicFile(this)
    val stream = file.startWrite()
    try {
        stream.write(bytes)
        file.finishWrite(stream)
    } catch (e: Exception) {
        file.failWrite(stream)
        throw e
    }
}

class CoverCache internal constructor(
    private val directory: File, items: List<LibraryItem>,
    private val client: AIOBooksClient, private val endpoint: Endpoint, extraPaths: List<String> = emptyList()
) {
    private val external = OkHttpClient.Builder().followSslRedirects(false).build()
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val paths = items.mapTo(mutableSetOf()) { it.cover }.apply { addAll(extraPaths) }
    private val updates = mutableStateMapOf<String, Int>()
    private var libraryVersion by mutableIntStateOf(0)
    private var libraryPaths by mutableStateOf(paths.toSet())
    fun version(path: String) = (updates[path] ?: 0) + if (path in libraryPaths) libraryVersion else 0
    private val verified = mutableSetOf<String>()
    private data class Cached(val bitmap: ImageBitmap, val limit: Int) {
        val cost get() = bitmap.asAndroidBitmap().allocationByteCount
    }
    private val images = LinkedHashMap<String, Cached>(120, .75f, true)
    private class Pending(var limit: Int) {
        lateinit var task: Deferred<ImageBitmap?>
        var waiters = 0
    }
    private val pending = mutableMapOf<String, Pending>()
    init { directory.mkdirs() }

    @Synchronized fun cached(path: String, limit: Int = 1) = images[path]?.takeIf { it.limit >= limit }?.bitmap

    suspend fun image(path: String, limit: Int = 800): ImageBitmap? {
        currentCoroutineContext().ensureActive()
        if (path.isEmpty()) return null
        val request = synchronized(this) {
            cached(path, limit)?.let { return it }
            pending.getOrPut(path) {
                val entry = Pending(limit)
                entry.task = scope.async(start = CoroutineStart.LAZY) {
                    val bytes = load(path) ?: return@async null
                    while (true) {
                        ensureActive()
                        val size = synchronized(this@CoverCache) { entry.limit }
                        val decoded = thumbnail(bytes, size) ?: return@async null
                        synchronized(this@CoverCache) {
                            if (size == entry.limit && pending[path] === entry) {
                                images[path] = Cached(decoded, size)
                                while (images.size > 120 || images.values.sumOf { it.cost } > 32 * 1024 * 1024)
                                    images.remove(images.keys.first())
                                pending.remove(path)
                                return@async decoded
                            }
                        }
                    }
                    @Suppress("UNREACHABLE_CODE") null
                }
                entry
            }.apply {
                this.limit = maxOf(this.limit, limit)
                waiters++
            }
        }
        try { return request.task.await() }
        finally {
            synchronized(this) {
                if (--request.waiters == 0 && pending[path] === request) {
                    pending.remove(path)
                    request.task.cancel()
                }
            }
        }
    }

    @Synchronized fun cancelPending() {
        pending.values.forEach { it.task.cancel() }
        pending.clear()
    }

    suspend fun clear() = withContext(Dispatchers.IO) {
        synchronized(this@CoverCache) {
            cancelPending()
            images.clear()
            verified.clear()
            // These are cached cover files. Downloaded books have a separate store.
            directory.listFiles()?.forEach { it.delete() }
        }
    }

    private fun file(path: String) = File(directory, hash(path))
    suspend fun invalidate(path: String) {
        removeCached(path)
        updates[path] = (updates[path] ?: 0) + 1
    }

    private suspend fun removeCached(path: String) = withContext(Dispatchers.IO) {
        synchronized(this@CoverCache) {
            pending.remove(path)?.task?.cancel()
            images.remove(path)
            verified.remove(path)
            file(path).delete()
        }
    }

    suspend fun offlineImage(path: String, limit: Int): ImageBitmap? = withContext(Dispatchers.IO) {
        cached(path, limit) ?: runCatching { thumbnail(file(path).readBytes(), limit) }.getOrNull()
    }

    suspend fun persist(path: String) = withContext(Dispatchers.IO) {
        if (path.isNotEmpty()) {
            synchronized(this@CoverCache) { paths.add(path) }
            if (!file(path).exists()) load(path)
        }
    }

    suspend fun update(items: List<LibraryItem>, extras: List<String>) {
        val next = items.mapTo(mutableSetOf()) { it.cover }.apply { addAll(extras); remove("") }
        val removed = synchronized(this) {
            val old = paths - next
            for (path in paths + next) {
                pending.remove(path)?.task?.cancel()
                images.remove(path)
            }
            verified.clear()
            paths.clear()
            paths.addAll(next)
            old
        }
        libraryPaths = next
        libraryVersion++
        for (path in removed) removeCached(path)
    }

    private suspend fun load(path: String): ByteArray? {
        val target = file(path)
        val current = synchronized(this) { path in verified }
        if (current && target.isFile)
            runCatching { target.readBytes() }.getOrNull()?.let { return it }
        val key = path.toIntOrNull()
        val url = path.toHttpUrlOrNull()
        val bytes = when {
            key != null -> client.coverPreview(key).data
            url?.isHttps == true && runCatching { client.server.resource(path) }.isFailure -> {
                if (url.username.isNotEmpty() || url.password.isNotEmpty()) return null
                val sharp = if (url.host.endsWith("mzstatic.com")) path.replace(Regex("""/\d+x\d+(?=[^/]*$)"""), "/1200x1200") else path
                fetch(sharp) ?: return null
            }
            else -> client.serverCover(endpoint.path(path)).data
        }
        val context = currentCoroutineContext()
        if (synchronized(this) { path in paths } && thumbnail(bytes, 32) != null) {
            synchronized(this) {
                context.ensureActive()
                if (path in paths) { target.atomicWrite(bytes); verified.add(path) }
            }
        }
        return bytes
    }

    private suspend fun fetch(url: String): ByteArray? = suspendCancellableCoroutine { continuation ->
        val call = external.newCall(Request.Builder().url(url).build())
        continuation.invokeOnCancellation { call.cancel() }
        call.enqueue(object : Callback {
            override fun onFailure(call: Call, e: java.io.IOException) { continuation.resumeWithException(e) }
            override fun onResponse(call: Call, response: Response) {
                continuation.resumeWith(runCatching {
                    response.use { if (it.code == 200) it.body.bytes() else null }
                })
            }
        })
    }

    internal fun thumbnail(bytes: ByteArray, limit: Int): ImageBitmap? = runCatching {
        ImageDecoder.decodeBitmap(ImageDecoder.createSource(ByteBuffer.wrap(bytes))) { decoder, info, _ ->
            decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
            val (w, h) = info.size.let { it.width to it.height }
            val ratio = minOf(1.0, limit.toDouble() / maxOf(w, h))
            decoder.setTargetSize(maxOf(1, (w * ratio).toInt()), maxOf(1, (h * ratio).toInt()))
        }.takeIf { minOf(it.width, it.height) > 8 }?.asImageBitmap()
    }.getOrNull()
}

internal class ChapterCovers(private val model: AppModel) {
    @Serializable
    data class Choice(val file: Int = 0, val page: Int? = null)

    private val lock = Mutex()
    private val key = "chapter.covers.${model.accountID}"
    var pending by mutableStateOf(runCatching {
        kitJson.decodeFromString<Map<String, Choice>>(model.app.storage.getString(key, null) ?: "{}")
    }.getOrDefault(emptyMap()))
        private set

    private fun save(choices: Map<String, Choice>) {
        pending = choices
        model.app.storage.edit().putString(key, kitJson.encodeToString(choices)).apply()
    }

    suspend fun choose(item: LibraryItem, file: Int, page: Int?) = lock.withLock {
        val choice = Choice(file, page)
        if (model.offline || model.needsSignIn) save(pending + (item.id to choice))
        else apply(item, choice)
    }

    suspend fun sync(items: List<LibraryItem>) = lock.withLock {
        val byId = items.associateBy { it.id }
        for ((id, choice) in pending) {
            val item = byId[id]
            if (item == null) save(pending - id)
            else try { apply(item, choice) }
            catch (e: ClientError.http) {
                if (e.status !in listOf(404, 415)) throw e
                save(pending - id)
                model.toast = "A cover page for ${item.title} is no longer available."
            }
        }
    }

    private suspend fun apply(item: LibraryItem, choice: Choice) {
        model.client.setChapterCover(item.id, choice.file, choice.page)
        model.covers.invalidate(item.cover)
        save(pending - item.id)
        if (model.local(item.id) != null) {
            try { withTimeoutOrNull(5_000) { model.covers.persist(item.cover) } }
            catch (e: CancellationException) { throw e }
            catch (_: Exception) { /* The server can provide the cover when connectivity returns. */ }
        }
    }
}

@Composable
fun AppModel.Cover(path: String, title: String, author: String, kind: BookKind,
                   modifier: Modifier = Modifier, source: String? = null, natural: Boolean = false,
                   illuminate: Boolean = false, pixelLimit: Int = 800, ratio: Float? = null,
                   fallback: String = "", chapter: LibraryItem? = null) {
    val version = covers.version(path)
    val fallbackVersion = covers.version(fallback)
    val localChapter = chapter?.let { local(it.id) }
    val chapterChoice = chapter?.takeIf { it.cover == path }?.let { chapterCovers.pending[it.id] }
    var image by remember(covers, path, pixelLimit, version) { mutableStateOf(covers.cached(path, pixelLimit)) }
    LaunchedEffect(covers, path, fallback, pixelLimit, version, fallbackVersion, offline, localChapter, chapterChoice) {
        suspend fun load(cover: String): ImageBitmap? {
            if (offline && cover.isNotEmpty()) return covers.offlineImage(cover, pixelLimit)
            return try { covers.image(cover, pixelLimit) }
            catch (e: CancellationException) { throw e }
            catch (e: Exception) {
                expired(e)
                if (e.isConnectivityFailure || e == ClientError.previewTimedOut || e is ClientError.unauthorized)
                    covers.offlineImage(cover, pixelLimit) else null
            }
        }
        suspend fun firstPage(): ImageBitmap? = localChapter?.let {
            withContext(Dispatchers.IO) {
                val file = chapterChoice?.file ?: 0
                val page = chapterChoice?.page ?: 0
                val bytes = try { it.page(file, page).inlineImage }
                catch (e: CancellationException) { throw e }
                catch (_: Exception) { null }
                bytes?.let { covers.thumbnail(it, pixelLimit) }
            }
        }
        if (image == null && !offline) image = covers.offlineImage(path, pixelLimit)
        image = if (chapterChoice != null) firstPage() ?: load(fallback)
        else load(path) ?: firstPage() ?: load(fallback)
    }
    CoverView(title, author, kind.rawValue, image, modifier, source, natural, illuminate, ratioOverride = ratio)
}
