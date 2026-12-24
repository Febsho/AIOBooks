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
    private val client: AIOBooksClient, private val endpoint: Endpoint
) {
    private val external = OkHttpClient.Builder().followSslRedirects(false).build()
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val paths = items.mapTo(mutableSetOf()) { it.cover }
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
            // These are cached cover files. Downloaded books have a separate store.
            directory.listFiles()?.forEach { it.delete() }
        }
    }

    private fun file(path: String) = File(directory, hash(path))
    suspend fun invalidate(path: String) = withContext(Dispatchers.IO) {
        synchronized(this@CoverCache) {
            pending.remove(path)?.task?.cancel()
            images.remove(path)
            file(path).delete()
        }
    }

    suspend fun persist(path: String) = withContext(Dispatchers.IO) {
        if (path.isNotEmpty()) {
            synchronized(this@CoverCache) { paths.add(path) }
            if (!file(path).exists()) load(path)
        }
    }

    suspend fun update(items: List<LibraryItem>) {
        val next = items.mapTo(mutableSetOf()) { it.cover }
        val removed = synchronized(this) { (paths - next).also { paths.clear(); paths.addAll(next) } }
        for (path in removed) invalidate(path)
        for (path in next) {
            currentCoroutineContext().ensureActive()
            if (synchronized(this) { path in paths }) runCatching { persist(path) }
        }
    }

    private suspend fun load(path: String): ByteArray? {
        val target = file(path)
        if (synchronized(this) { path in paths } && target.exists())
            runCatching { target.readBytes() }.getOrNull()?.let { return it }
        val key = path.toIntOrNull()
        val url = path.toHttpUrlOrNull()
        val bytes = when {
            key != null -> client.coverPreview(key).data
            url?.isHttps == true && runCatching { client.server.resource(path) }.isFailure -> {
                if (url.username.isNotEmpty() || url.password.isNotEmpty()) return null
                val sharp = if (url.host.endsWith("mzstatic.com")) path.replace("400x400", "1200x1200") else path
                fetch(sharp) ?: return null
            }
            else -> client.resource(endpoint.path(path)).data
        }
        val context = currentCoroutineContext()
        if (synchronized(this) { path in paths } && thumbnail(bytes, 32) != null) {
            synchronized(this) {
                context.ensureActive()
                if (path in paths) target.atomicWrite(bytes)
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

    private fun thumbnail(bytes: ByteArray, limit: Int): ImageBitmap? = runCatching {
        ImageDecoder.decodeBitmap(ImageDecoder.createSource(ByteBuffer.wrap(bytes))) { decoder, info, _ ->
            decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
            val (w, h) = info.size.let { it.width to it.height }
            val ratio = minOf(1.0, limit.toDouble() / maxOf(w, h))
            decoder.setTargetSize(maxOf(1, (w * ratio).toInt()), maxOf(1, (h * ratio).toInt()))
        }.takeIf { minOf(it.width, it.height) > 8 }?.asImageBitmap()
    }.getOrNull()
}

@Composable
fun AppModel.Cover(path: String, title: String, author: String, kind: BookKind,
                   modifier: Modifier = Modifier, source: String? = null, natural: Boolean = false,
                   illuminate: Boolean = false, pixelLimit: Int = 800, ratio: Float? = null) {
    var image by remember(covers, path, pixelLimit) { mutableStateOf(covers.cached(path, pixelLimit)) }
    LaunchedEffect(covers, path, pixelLimit) {
        try { image = covers.image(path, pixelLimit) } catch (e: Exception) { expired(e) }
    }
    CoverView(title, author, kind.rawValue, image, modifier, source, natural, illuminate, ratioOverride = ratio)
}
