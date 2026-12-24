package me.febsho.aiobooks.feature.reader

import android.content.ContentValues
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.provider.MediaStore
import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.core.content.FileProvider
import java.io.File
import kotlinx.coroutines.*
import me.febsho.aiobooks.design.*
import me.febsho.aiobooks.kit.*
import me.febsho.aiobooks.shell.*

private fun save(context: Context, image: Bitmap): Boolean {
    val values = ContentValues().apply {
        put(MediaStore.Images.Media.DISPLAY_NAME, "panel-${System.currentTimeMillis()}.png")
        put(MediaStore.Images.Media.MIME_TYPE, "image/png")
        put(MediaStore.Images.Media.RELATIVE_PATH, "Pictures/AIOBooks")
    }
    val uri = context.contentResolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values) ?: return false
    var written = false
    try {
        written = context.contentResolver.openOutputStream(uri)?.use { image.compress(Bitmap.CompressFormat.PNG, 100, it) } == true
        return written
    } finally { if (!written) context.contentResolver.delete(uri, null, null) }
}

internal fun shareImageUri(context: Context, image: Bitmap, label: String): android.net.Uri {
    val folder = File(context.cacheDir, "share").apply { mkdirs() }
    val file = File.createTempFile(label, ".png", folder)
    file.outputStream().use { check(image.compress(Bitmap.CompressFormat.PNG, 100, it)) }
    return FileProvider.getUriForFile(context, context.packageName + ".files", file)
}

internal fun shareImage(context: Context, uri: android.net.Uri, title: String) {
    context.startActivity(Intent.createChooser(Intent(Intent.ACTION_SEND).setType("image/png")
        .putExtra(Intent.EXTRA_STREAM, uri).apply { clipData = ClipData.newRawUri(title, uri) }
        .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION), title))
}

/** Crops one panel of the page, optionally with emptied speech bubbles, to save or share it. */
@Composable
fun PanelExport(pages: List<Int>, rtl: Boolean, initialPanel: Int,
                loadPage: suspend (Int) -> ImageBitmap, onDismiss: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var selected by remember { mutableIntStateOf(0) }
    var panels by remember { mutableStateOf<List<ComicPanel>>(emptyList()) }
    var index by remember { mutableIntStateOf(initialPanel) }
    var empty by remember { mutableStateOf(false) }
    var source by remember { mutableStateOf<Bitmap?>(null) }
    var image by remember { mutableStateOf<Bitmap?>(null) }
    var message by remember { mutableStateOf<String?>(null) }
    var working by remember { mutableStateOf<String?>("Preparing page…") }
    var busy by remember { mutableStateOf(false) }
    LaunchedEffect(selected) {
        image = null
        source = null
        panels = emptyList()
        message = null
        working = "Preparing page…"
        try {
            val page = loadPage(pages.getOrNull(selected) ?: error("No page available.")).asAndroidBitmap()
            panels = detectPanels(page, rtl)
            index = if (selected == 0) initialPanel else -1
            source = page
        } catch (e: CancellationException) { throw e }
        catch (e: Exception) { message = e.message ?: "Couldn’t load the full page." }
        finally { working = null }
    }
    LaunchedEffect(source, index, empty) {
        val page = source ?: return@LaunchedEffect
        val panel = panels.getOrNull(index)
        image = null
        message = null
        working = if (empty) "Recognizing text…" else null
        try {
            val cut = withContext(Dispatchers.Default) {
                if (panel == null) page else {
                    val x = (panel.x * page.width).toInt().coerceIn(0, page.width - 1)
                    val y = (panel.y * page.height).toInt().coerceIn(0, page.height - 1)
                    Bitmap.createBitmap(page, x, y, (panel.width * page.width).toInt().coerceIn(1, page.width - x),
                        (panel.height * page.height).toInt().coerceIn(1, page.height - y))
                }
            }
            image = if (empty) emptyBubbles(cut) else cut
            if (empty && image === cut) message = "No speech bubble text recognized."
        } catch (e: CancellationException) { throw e }
        catch (_: Exception) { message = "Couldn’t prepare this image." }
        finally { working = null }
    }
    fun perform(action: String) {
        val bitmap = image ?: return
        busy = true
        scope.launch {
            try {
                if (action == "Save") {
                    message = if (withContext(Dispatchers.IO) { save(context, bitmap) }) "Saved to Pictures." else "Couldn’t save the image."
                } else {
                    val uri = withContext(Dispatchers.IO) { shareImageUri(context, bitmap, "Page") }
                    if (action == "Copy") {
                        context.getSystemService(ClipboardManager::class.java).setPrimaryClip(
                            ClipData.newUri(context.contentResolver, "Page image", uri))
                        message = "Copied image."
                    } else shareImage(context, uri, "Share page")
                }
            } catch (e: CancellationException) { throw e }
            catch (_: Exception) { message = "Couldn’t ${action.lowercase()} the image." }
            finally { busy = false }
        }
    }
    BookSheet(onDismiss) {
        Column(Modifier.verticalScroll(rememberScrollState()).padding(horizontal = 20.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Heading("Save or share panel")
            if (pages.size > 1) Chips(pages.map { "Page ${it + 1}" }, selected, { selected = it })
            if (panels.isNotEmpty()) Chips(listOf("Full page") + panels.indices.map { "Panel ${it + 1}" },
                index + 1, { index = it - 1 })
            image?.let { bitmap ->
                val preview = remember(bitmap) { bitmap.asImageBitmap() }
                Image(preview, if (index < 0) "Full page preview" else "Panel preview",
                    Modifier.fillMaxWidth().heightIn(max = 360.dp))
            }
            FormRow("Empty speech bubbles", chevron = false) { IOSSwitch(empty, { empty = it }) }
            working?.let { LoadingView(it) }
            message?.let { Secondary(it) }
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                listOf("Save", "Share", "Copy").forEach { action ->
                    GlassButton({ perform(action) }, enabled = image != null && !busy) { Text(action) }
                }
            }
        }
    }
}
