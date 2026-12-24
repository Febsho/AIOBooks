package me.febsho.aiobooks.feature.settings

import android.os.StatFs
import android.text.format.Formatter
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.*
import me.febsho.aiobooks.core.*
import me.febsho.aiobooks.design.*
import me.febsho.aiobooks.feature.catalog.MenuPicker
import me.febsho.aiobooks.kit.*
import me.febsho.aiobooks.shell.*

@Composable
internal fun DownloadsManager(model: AppModel, insets: PaddingValues) {
    val context = LocalContext.current
    var sort by remember { mutableStateOf("date") }
    var selected by remember { mutableStateOf<Set<String>>(emptySet()) }
    var selecting by remember { mutableStateOf(false) }
    var confirm by remember { mutableStateOf<Set<String>>(emptySet()) }
    var sizeInfo by remember { mutableStateOf<Pair<Map<String, Long>, Long>?>(null) }
    val downloads = model.titles
    val transferCount = model.fractions.size
    LaunchedEffect(downloads, transferCount) {
        do {
            val storage = withContext(Dispatchers.IO) {
                val sizes = downloads.mapValues { it.value.diskBytes() }
                val bytes = runCatching { StatFs(model.directory.path).totalBytes }.getOrDefault(0)
                sizes to bytes
            }
            sizeInfo = storage
            if (transferCount == 0) break
            delay(1500)
        } while (true)
    }
    val sizes = sizeInfo?.first.orEmpty()
    val shown = downloads.values.sortedWith(when (sort) {
        "size" -> compareByDescending<OfflineTitle> { sizes[it.item.id] ?: 0L }.thenBy { it.item.title.lowercase() }
        "title" -> compareBy { it.item.title.lowercase() }
        else -> compareByDescending { it.downloadedAt }
    })
    Page(insets) {
        item {
            FormSection(header = "On-device storage") {
                val used = sizes.values.sum()
                val total = sizeInfo?.second ?: 0
                Column(Modifier.fillMaxWidth().padding(14.dp), verticalArrangement = Arrangement.spacedBy(9.dp)) {
                    Text(if (sizeInfo == null) "Calculating storage…" else "${Formatter.formatFileSize(context, used)} used by downloads")
                    if (total > 0) LinearProgressIndicator({ (used.toDouble() / total).toFloat().coerceIn(0f, 1f) },
                        Modifier.fillMaxWidth(), color = LocalAccent.current)
                }
                FormRow("Remove when finished", chevron = false) {
                    IOSSwitch(model.removeFinishedDownloads, model::setRemoveFinished)
                }
            }
        }
        item {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Box(Modifier.weight(1f)) {
                    MenuPicker("Sort", sort, listOf("date" to "Download date", "size" to "Size", "title" to "Title")) { sort = it }
                }
                if (shown.isNotEmpty()) {
                    GlassButton({ selecting = !selecting; selected = emptySet() }) { Text(if (selecting) "Done" else "Select") }
                    GlassMenuButton(Icons.Default.MoreHoriz, "Download actions", listOf(
                        BookAction("Select all", enabled = selecting) { selected = downloads.keys },
                        BookAction("Delete all", destructive = true) { confirm = downloads.keys },
                    ))
                }
            }
        }
        if (selecting && selected.isNotEmpty()) item {
            GlassButton({ confirm = selected }) { Text("Delete ${selected.size} selected") }
        }
        if (shown.isEmpty()) item { EmptyView("No downloads", Icons.Default.Download, message = "Download a title from My Library to open it offline.") }
        items(shown, key = { it.item.id }) { title ->
            val item = title.item
            val progress = model.fractions[item.id]
            val error = model.downloadErrors[item.id]
            val status = when {
                title.complete -> "Downloaded"
                item.id in model.pausedDownloads -> "Paused"
                error != null -> error
                progress != null -> if (progress <= 0) "Waiting to download" else "Downloading ${(progress * 100).toInt()}%"
                else -> "Waiting to resume"
            }
            FormSection {
                Row(Modifier.fillMaxWidth().padding(10.dp), horizontalArrangement = Arrangement.spacedBy(10.dp),
                    verticalAlignment = Alignment.CenterVertically) {
                    if (selecting) IOSSwitch(item.id in selected, {
                        selected = if (it) selected + item.id else selected - item.id
                    })
                    model.Cover(item.cover, item.title, item.author, item.kind, Modifier.width(44.dp), ratio = .70f, pixelLimit = 200)
                    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                        Text(item.title, maxLines = 2, style = Theme.bookCaption)
                        Secondary("${item.kind.singular()} · ${sizes[item.id]?.let { Formatter.formatFileSize(context, it) } ?: "Calculating size…"}", lines = 1)
                        Secondary(status, lines = 2)
                        if (progress != null) LinearProgressIndicator({ progress.toFloat().coerceIn(0f, 1f) },
                            Modifier.fillMaxWidth(), color = LocalAccent.current)
                    }
                    if (!selecting) GlassMenuButton(Icons.Default.MoreHoriz, "Actions for ${item.title}", buildList {
                        if (title.complete) add(BookAction("Open", Icons.Default.PlayArrow) { model.open(item) })
                        if (progress != null) add(BookAction("Pause", Icons.Default.Pause) { model.pauseDownload(item.id) })
                        if (!title.complete && progress == null) add(BookAction(if (error != null) "Retry" else "Resume",
                            Icons.Default.Download) { model.download(item, title.options) })
                        add(BookAction(if (title.complete) "Delete download" else "Cancel download", Icons.Default.Delete,
                            destructive = true) { confirm = setOf(item.id) })
                    })
                }
            }
        }
    }
    if (confirm.isNotEmpty()) ConfirmationDialog("Remove ${confirm.size} ${if (confirm.size == 1) "download" else "downloads"}?",
        "This frees space on this device.",
        listOf(BookAction("Remove", destructive = true) {
            confirm.forEach { model.removeDownload(it) }
            selected = emptySet()
            confirm = emptySet()
        }), { confirm = emptySet() })
}
