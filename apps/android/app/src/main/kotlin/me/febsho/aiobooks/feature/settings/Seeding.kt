package me.febsho.aiobooks.feature.settings

import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.*
import me.febsho.aiobooks.core.*
import me.febsho.aiobooks.design.*
import me.febsho.aiobooks.kit.*
import me.febsho.aiobooks.shell.*

/** The torrents in the server's qBittorrent. */
@Composable
fun SeedingView(model: AppModel, insets: PaddingValues) {
    var torrents by remember { mutableStateOf<List<Torrent>?>(null) }
    var message by remember { mutableStateOf<String?>(null) }
    var busy by remember { mutableStateOf(false) }
    var magnet by remember { mutableStateOf("") }
    var removing by remember { mutableStateOf<Torrent?>(null) }
    val context = LocalContext.current

    fun run(block: suspend () -> Unit) {
        if (busy) return
        busy = true
        message = null
        model.scope.launch {
            try { block(); torrents = model.client.torrents() }
            catch (e: CancellationException) { throw e }
            catch (e: Exception) { if (!model.expired(e)) message = errorMessage(e) }
            finally { busy = false }
        }
    }
    val pick = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri != null) run {
            val data = withContext(Dispatchers.IO) {
                context.contentResolver.openInputStream(uri)!!.use { it.readBytes() }
            }
            model.client.addTorrentFile("upload.torrent", data)
        }
    }
    LaunchedEffect(Unit) { run {} }

    Page(insets, horizontal = 0) {
        item {
            FormSection(header = "Torrents", footer = "Torrents from your search stay in qBittorrent and keep seeding.") {
                val list = torrents
                if (list == null) FormRow(if (busy) "Loading …" else "Not available", chevron = false, divider = false)
                else if (list.isEmpty()) FormRow("No torrents yet", chevron = false, divider = false)
                else list.forEach { torrent ->
                    Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 12.dp),
                        Arrangement.spacedBy(6.dp)) {
                        Text(torrent.name)
                        Secondary(listOf(torrent.stateName,
                            if (torrent.done) "seeded for ${span(torrent.seedingTime)}" else "${(torrent.progress * 100).toInt()}%",
                            if (torrent.upspeed > 0) "↑ ${android.text.format.Formatter.formatShortFileSize(context, torrent.upspeed)}/s" else null)
                            .filterNotNull().joinToString(" · "))
                        if (!torrent.done) LinearProgressIndicator({ torrent.progress.toFloat().coerceIn(0f, 1f) },
                            Modifier.fillMaxWidth())
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            GlassButton({ run { model.client.torrentAction(if (torrent.paused) "resume" else "pause", torrent.hash) } },
                                enabled = !busy) { Text(if (torrent.paused) "Resume" else "Pause") }
                            GlassButton({ removing = torrent }, enabled = !busy) { Text("Remove", color = Theme.destructive) }
                        }
                    }
                }
            }
        }
        item {
            FormSection(header = "Add a torrent") {
                Column(Modifier.padding(horizontal = 16.dp, vertical = 12.dp), Arrangement.spacedBy(9.dp)) {
                    Field("Magnet link", magnet) { magnet = it }
                    GlassButton({ run { model.client.addMagnet(magnet.trim()); magnet = "" } },
                        enabled = !busy && magnet.isNotBlank()) { Text("Add magnet link") }
                    GlassButton({ pick.launch(arrayOf("application/x-bittorrent", "application/octet-stream")) },
                        enabled = !busy) { Text("Add torrent file") }
                }
            }
        }
        item {
            Column(Modifier.padding(horizontal = 16.dp), Arrangement.spacedBy(8.dp)) {
                message?.let { Secondary(it) }
                GlassButton({ run {} }, enabled = !busy) { Text("Refresh") }
            }
        }
    }
    removing?.let { torrent ->
        ConfirmationDialog("Remove torrent?", "${torrent.name} stops seeding. The downloaded files are kept.",
            listOf(BookAction("Remove") { run { model.client.torrentAction("delete", torrent.hash) } })) { removing = null }
    }
}

private fun span(seconds: Long): String {
    val days = seconds / 86400
    val hours = seconds % 86400 / 3600
    val minutes = seconds % 3600 / 60
    return if (days > 0) "${days}d ${hours}h" else if (hours > 0) "${hours}h ${minutes}m" else "${minutes}m"
}
