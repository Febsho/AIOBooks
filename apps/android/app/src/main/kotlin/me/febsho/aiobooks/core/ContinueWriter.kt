package me.febsho.aiobooks.core

import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Rect
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.graphics.toArgb
import java.io.ByteArrayOutputStream
import java.io.File
import kotlin.math.roundToInt
import kotlinx.coroutines.*
import kotlinx.coroutines.Job
import kotlinx.serialization.*
import me.febsho.aiobooks.design.artworkColors
import me.febsho.aiobooks.kit.*

@Serializable
data class ContinueSnapshot(
    val token: String, val title: String, val author: String, val format: String,
    val percent: Int, val remaining: String?, val source: String, val hue: Double?, val playing: Boolean = false
) {
    val url get() = "aiobooks://continue/$token"
    fun cover(context: Context): File? = if (hue != null && source.matches(Regex("[a-f0-9]{32}")))
        File(context.noBackupFilesDir, "continue/$source.jpg").takeIf { it.isFile } else null

    companion object {
        fun read(context: Context): List<ContinueSnapshot> = runCatching {
            kitJson.decodeFromString<List<ContinueSnapshot>>(File(context.noBackupFilesDir, "continue/books.json").readText())
        }.getOrDefault(emptyList())
    }
}

class ContinueWriter internal constructor(private val app: BooksApp) {
    companion object {
        fun token(account: String, id: String) = hash("$account\n$id").take(32)
    }
    private val directory = File(app.noBackupFilesDir, "continue").apply { mkdirs() }
    private var last = ContinueSnapshot.read(app)
    private var artwork: Job? = null
    private var saving: Job? = null

    suspend fun clear() {
        artwork?.cancelAndJoin()
        saving?.join()
        withContext(Dispatchers.IO) {
            directory.listFiles()?.forEach { it.delete() }
            notifyWidgets()
        }
        last = emptyList()
    }

    private fun notifyWidgets() {
        val manager = AppWidgetManager.getInstance(app)
        for (provider in manager.getInstalledProvidersForPackage(app.packageName, android.os.Process.myUserHandle())) {
            val ids = manager.getAppWidgetIds(provider.provider)
            if (ids.isNotEmpty()) app.sendBroadcast(Intent(AppWidgetManager.ACTION_APPWIDGET_UPDATE)
                .setComponent(provider.provider).putExtra(AppWidgetManager.EXTRA_APPWIDGET_IDS, ids))
        }
    }

    private fun publish(books: List<ContinueSnapshot>) {
        if (books == last) return
        val removed = last.map { it.source }.toSet() - books.map { it.source }.toSet()
        last = books
        val previous = saving
        saving = app.io.launch {
            previous?.join()
            runCatching {
                File(directory, "books.json").atomicWrite(kitJson.encodeToString(books).encodeToByteArray())
                removed.filter { it.isNotEmpty() }.forEach { File(directory, "$it.jpg").delete() }
                notifyWidgets()
            }
        }
    }

    fun update(model: AppModel) {
        if (!model.active) return
        val selected = model.playback.current
        val candidates = model.works.collapse(model.library.filter { !model.saved.isSetAside(it) ||
            (selected?.id == it.id && model.playback.playing) })
            .map { item ->
                selected?.takeIf { model.playback.playing && model.works.key(it) == model.works.key(item) } ?: item
            }
        val recent = candidates.mapNotNull { item ->
            val position = model.positions[item.id]?.takeIf { it.reset != true && it.at > 0 }
                ?: if (selected?.id == item.id || model.playback.reading?.id == item.id) Position(at = System.currentTimeMillis()) else null
            position?.let { item to it }
        }.sortedWith(compareByDescending<Pair<LibraryItem, Position>> { it.first.id == selected?.id }.thenByDescending { it.second.at })
        val counts = mutableMapOf<String, Int>()
        val missing = mutableMapOf<String, String>()
        val books = recent.mapNotNull { (item, mark) ->
            val format = when (item.kind) {
                BookKind.audio -> "Audiobook"
                BookKind.ebook -> "E-book"
                BookKind.comic -> "Comic"
                BookKind.manga -> "Manga"
                else -> "Book"
            }
            if (counts.getOrDefault(format, 0) >= 3) return@mapNotNull null
            counts[format] = counts.getOrDefault(format, 0) + 1
            val key = token(model.accountID, item.id)
            val source = if (item.cover.isEmpty()) "" else token(key, item.cover)
            val hue = last.find { it.source == source }?.hue
            if (hue == null && source.isNotEmpty()) missing[source] = item.cover
            ContinueSnapshot(key, item.title.take(96), item.author.take(64), format,
                (mark.done.coerceIn(0.0, 1.0) * 100).roundToInt(), remaining(item, mark), source, hue, selected?.id == item.id && model.playback.playing)
        }
        if (books.map { it.source }.toSet() != last.map { it.source }.toSet()) {
            artwork?.cancel()
            artwork = null
        }
        publish(books)
        if (artwork?.isActive == true || missing.isEmpty()) return
        artwork = model.scope.launch {
            val ready = mutableMapOf<String, Double>()
            fun flush() {
                publish(last.map { book -> ready[book.source]?.let { book.copy(hue = it) } ?: book })
                ready.clear()
            }
            coroutineScope {
                for ((key, path) in missing) launch {
                    val hue = runCatching {
                        withContext(Dispatchers.IO) { art(model, key, path) }
                    }.getOrNull() ?: return@launch
                    ensureActive()
                    ready[key] = hue
                    if (key == last.firstOrNull()?.source) flush()
                }
            }
            flush()
        }
    }

    private suspend fun art(model: AppModel, key: String, path: String): Double? {
        val image = model.covers.cached(path) ?: runCatching { model.covers.image(path, 280) }.getOrNull()
            ?: model.catalog.artwork(path, "", model, 280) ?: return null
        val hsv = FloatArray(3)
        val hue = artworkColors(image).firstOrNull()?.let {
            Color.colorToHSV(it.toArgb(), hsv)
            hsv[0] / 360.0
        } ?: 0.6
        for (edge in listOf(280, 200, 136, 88)) {
            val scale = minOf(1.0, edge.toDouble() / maxOf(image.width, image.height))
            val w = maxOf(1, (image.width * scale).toInt())
            val h = maxOf(1, (image.height * scale).toInt())
            val bitmap = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
            Canvas(bitmap).apply {
                drawColor(Color.WHITE)
                drawBitmap(image.asAndroidBitmap(), null, Rect(0, 0, w, h), Paint(Paint.FILTER_BITMAP_FLAG))
            }
            val bytes = ByteArrayOutputStream()
            bitmap.compress(Bitmap.CompressFormat.JPEG, 72, bytes)
            if (bytes.size() <= 12 * 1024) {
                currentCoroutineContext().ensureActive()
                File(directory, "$key.jpg").atomicWrite(bytes.toByteArray())
                return hue
            }
        }
        return null
    }

    private fun remaining(item: LibraryItem, mark: Position): String? {
        if (item.kind == BookKind.audio) {
            val left = mark.left?.takeIf { it > 0 } ?: return null
            val minutes = (left / 60).toLong()
            return when {
                minutes < 1 -> "<1 min left"
                minutes < 60 -> "$minutes min left"
                else -> "${minutes / 60}h ${minutes % 60}m left"
            }
        }
        val page = (mark.value?.takeIf { it >= 0 && it < Int.MAX_VALUE } ?: return null).toInt() + 1
        val count = mark.count
        if (count != null && count >= page && (item.files.size <= 1 || mark.file == item.files.lastIndex)) {
            return if (count - page == 1) "1 page left" else "${count - page} pages left"
        }
        return "Page $page"
    }
}
