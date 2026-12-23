package me.febsho.aiobooks.feature.reader

import android.content.ContentValues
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
import kotlinx.coroutines.CancellationException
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
    return context.contentResolver.openOutputStream(uri)?.use { image.compress(Bitmap.CompressFormat.PNG, 100, it) } == true
}

private fun send(context: Context, image: Bitmap) {
    val folder = File(context.cacheDir, "share").apply { mkdirs() }
    val file = File(folder, "Panel.png")
    file.outputStream().use { image.compress(Bitmap.CompressFormat.PNG, 100, it) }
    val uri = FileProvider.getUriForFile(context, context.packageName + ".files", file)
    context.startActivity(Intent.createChooser(Intent(Intent.ACTION_SEND).setType("image/png")
        .putExtra(Intent.EXTRA_STREAM, uri).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION), "Share panel"))
}

/** Crops one panel of the page, optionally with emptied speech bubbles, to save or share it. */
@Composable
fun PanelExport(page: ImageBitmap, rtl: Boolean, onDismiss: () -> Unit) {
    val context = LocalContext.current
    var panels by remember { mutableStateOf<List<ComicPanel>>(emptyList()) }
    var index by remember { mutableIntStateOf(0) }
    var empty by remember { mutableStateOf(false) }
    var image by remember { mutableStateOf<Bitmap?>(null) }
    var message by remember { mutableStateOf<String?>(null) }
    var working by remember { mutableStateOf<String?>("Preparing panel…") }
    LaunchedEffect(page) { panels = detectPanels(page.asAndroidBitmap(), rtl); working = null }
    LaunchedEffect(panels, index, empty) {
        val source = page.asAndroidBitmap()
        val panel = panels.getOrNull(index)
        val cut = if (panel == null) source else {
            val x = (panel.x * source.width).toInt().coerceIn(0, source.width - 1)
            val y = (panel.y * source.height).toInt().coerceIn(0, source.height - 1)
            Bitmap.createBitmap(source, x, y, (panel.width * source.width).toInt().coerceIn(1, source.width - x),
                (panel.height * source.height).toInt().coerceIn(1, source.height - y))
        }
        image = cut
        message = null
        if (empty) try {
            working = "Recognizing text…"
            val cleared = emptyBubbles(cut)
            if (cleared === cut) message = "No text recognized. Turn off the toggle to use the original."
            image = cleared
        } catch (e: CancellationException) { throw e } catch (e: Exception) { message = "Couldn’t remove the text." }
        finally { working = null }
    }
    BookSheet(onDismiss) {
        Column(Modifier.verticalScroll(rememberScrollState()).padding(horizontal = 20.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Heading("Save or share panel")
            if (panels.isNotEmpty()) Chips(panels.indices.map { "Panel ${it + 1}" } + "Full page",
                if (index in panels.indices) index else panels.size, { index = it })
            image?.let { Image(it.asImageBitmap(), "Panel", Modifier.fillMaxWidth().heightIn(max = 360.dp)) }
            FormRow("Empty speech bubbles", chevron = false) { IOSSwitch(empty, { empty = it }) }
            working?.let { Secondary(it) }
            message?.let { Secondary(it) }
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                GlassButton({ image?.let { message = if (save(context, it)) "Saved to Photos." else "Couldn’t save to Photos." } }) { Text("Save panel") }
                GlassButton({ image?.let { send(context, it) } }) { Text("Share panel") }
            }
        }
    }
}
