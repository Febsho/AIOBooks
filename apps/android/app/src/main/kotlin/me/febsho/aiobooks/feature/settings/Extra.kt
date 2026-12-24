package me.febsho.aiobooks.feature.settings

import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.*
import kotlinx.serialization.json.*
import me.febsho.aiobooks.core.*
import me.febsho.aiobooks.design.*
import me.febsho.aiobooks.feature.library.ReaderPaper
import me.febsho.aiobooks.kit.*
import me.febsho.aiobooks.shell.*

/** Extension sources (Aidoku), shown on the Connections page. */
@Composable
fun AidokuSection(model: AppModel) {
    var state by remember { mutableStateOf<AidokuState?>(null) }
    var address by remember { mutableStateOf("") }
    var filter by remember { mutableStateOf("") }
    var series by remember { mutableStateOf("") }
    var sources by remember { mutableStateOf<Map<String, String>?>(null) }
    var selected by remember { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }
    var message by remember { mutableStateOf<String?>(null) }
    fun act(block: suspend () -> Unit) {
        busy = true
        message = null
        model.scope.launch {
            try { block() }
            catch (e: CancellationException) { throw e }
            catch (e: Exception) { if (!model.expired(e)) message = errorMessage(e) }
            finally { busy = false }
        }
    }
    LaunchedEffect(Unit) { act { state = model.client.aidokuSources(); address = state?.index.orEmpty() } }
    FormSection(header = "Extension sources",
        footer = "Paste an HTTPS source-list URL that you choose. Only sources you connect are searched. Extensions can make network requests and may require sign-in.") {
        state?.entries?.forEach { entry ->
            AidokuRow(entry, busy) { action, user, secret ->
                act {
                    state = model.client.aidoku(action, entry.id, user, secret)
                    message = when (action) {
                        AidokuAction.login -> "Signed in."
                        AidokuAction.logout -> "Signed out."
                        AidokuAction.reset -> "Source cache cleared."
                        AidokuAction.update -> "Source list checked and package reloaded."
                        AidokuAction.remove -> null
                    }
                }
            }
        }
        Column(Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Field("Your source list URL (HTTPS)", address) { address = it; sources = null; selected = "" }
            GlassButton({ act { sources = model.client.aidokuIndex(address.trim()).sources } },
                enabled = !busy && address.startsWith("https://")) { Text("Load list") }
            sources?.let { list ->
                Field("Find a source", filter) { filter = it }
                list.filter { filter.isBlank() || "${it.key} ${it.value}".contains(filter.trim(), true) }
                    .entries.sortedBy { it.value }.take(20).forEach { (adapter, name) ->
                        FormRow(name, chevron = false, onClick = { selected = adapter }) {
                            if (selected == adapter) androidx.compose.material3.Icon(Icons.Default.Check, "Selected")
                        }
                    }
                if (selected == "multi.cubari") Field("Series JSON with direct image links", series) { series = it }
                GlassButton({ act {
                    state = model.client.connectAidoku(selected, address.trim(), series.trim().takeIf { selected == "multi.cubari" })
                    message = "Source connected."
                } }, prominent = true, enabled = !busy && selected.isNotEmpty()) { Text("Connect") }
            }
            if (busy) Secondary("Please wait …")
            message?.let { Text(it) }
        }
    }
}

@Composable
private fun AidokuRow(entry: AidokuEntry, busy: Boolean, perform: (AidokuAction, String?, String?) -> Unit) {
    var user by remember { mutableStateOf("") }
    var secret by remember { mutableStateOf("") }
    var confirm by remember { mutableStateOf(false) }
    Column(Modifier.padding(horizontal = 16.dp, vertical = 10.dp), verticalArrangement = Arrangement.spacedBy(9.dp)) {
        Text(entry.name, fontWeight = androidx.compose.ui.text.font.FontWeight.SemiBold)
        if (entry.adapter == "en.madokami") {
            val host = android.net.Uri.parse(entry.index).host ?: "your configured source list"
            Secondary("This login is shared. Only sign in if you trust the extension from $host.")
            Field("Madokami username", user) { user = it }
            Field("Madokami password", secret, secret = true) { secret = it }
            GlassButton({ val password = secret; secret = ""; perform(AidokuAction.login, user.trim(), password) },
                enabled = !busy && user.isNotBlank() && secret.isNotEmpty()) { Text("Sign in") }
        }
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            if (entry.adapter !in listOf("multi.mangadex", "multi.cubari"))
                GlassButton({ perform(AidokuAction.update, null, null) }, enabled = !busy) { Text("Update") }
            if (entry.adapter == "en.comix")
                GlassButton({ perform(AidokuAction.reset, null, null) }, enabled = !busy) { Text("Reset cache") }
            if (entry.adapter == "en.madokami")
                GlassButton({ perform(AidokuAction.logout, null, null) }, enabled = !busy) { Text("Sign out") }
            GlassButton({ confirm = true }, enabled = !busy) { Text("Disconnect", color = Theme.destructive) }
        }
    }
    if (confirm) ConfirmationDialog("Disconnect source?", "“${entry.name}” is no longer searched.",
        listOf(BookAction("Disconnect", destructive = true) { perform(AidokuAction.remove, null, null) })) { confirm = false }
}

private val choices = mapOf(
    "spread" to mapOf("1" to "Single", "2" to "Double", "cover" to "Cover + pairs"),
    "readZoom" to mapOf("fit" to "Fit page", "width" to "Fit width", "large" to "Enlarge"),
    "paperTone" to mapOf("original" to "Original", "warm" to "Warm", "night" to "Night"),
    "turn" to mapOf("flip" to "flip", "fade" to "fade", "none" to "none"),
)

/** Export and import in the web app's flat string format, so backups work on every client. */
private fun export(model: AppModel): String {
    val user = model.username
    return buildJsonObject {
        put("aio.prefs", kitJson.encodeToString(model.theme.prefs.copy(
            discoveryLanguage = model.saved.language, skipSilence = model.playback.skipSilence,
            onlineChapters = model.theme.prefs.onlineChapters ?: model.app.storage.getBoolean("aio.onlineChapters", true)
        )))
        put("sourceLanguage", model.theme.language)
        put("aio.goal.$user", model.goal.toString())
        put("aio.history.$user", kitJson.encodeToString(model.history))
        // The browser stores each reader control separately.
        for (kind in listOf(BookKind.ebook, BookKind.comic, BookKind.manga, BookKind.audio)) {
            if (!model.app.storage.contains(ReaderPaper.key(model.accountID, kind))) continue
            val paper = ReaderPaper.load(model, kind)
            val prefix = "aio.reader.$user.${kind.rawValue}."
            for ((web, values) in choices) {
                val native = when (web) { "spread" -> paper.layout; "readZoom" -> paper.size; "paperTone" -> paper.tone; else -> paper.turn }
                values.entries.firstOrNull { it.value == native }?.let { put(prefix + web, it.key) }
            }
            put(prefix + "textSize", paper.font.toString())
            put(prefix + "readDirection", if (paper.rtl) "rtl" else "ltr")
            put(prefix + "tapEdges", if (paper.edges) "yes" else "no")
            put(prefix + "preload", if (paper.preload) "on" else "off")
        }
        for ((id, position) in model.progress.snapshot.positions)
            if (position.reset != true) put("aio.media.$user.$id", kitJson.encodeToString(position))
    }.toString()
}

private suspend fun restore(model: AppModel, text: String) {
    val values = kitJson.parseToJsonElement(text).jsonObject.mapValues { it.value.jsonPrimitive.content }
    val user = model.username
    model.playback.stop()
    for ((key, value) in values) when {
        key == "aio.prefs" -> {
            val preferences = kitJson.decodeFromString<Preferences>(value)
            model.theme.prefs = preferences
            model.discoveryCategory = me.febsho.aiobooks.feature.catalog.catalogKinds
                .firstOrNull { it.rawValue == preferences.discoveryKind } ?: BookKind.audio
            preferences.skipSilence?.let(model.playback::changeSkipSilence)
        }
        key == "sourceLanguage" -> model.theme.language = value
        key == "aio.goal.$user" -> value.toIntOrNull()?.takeIf { it in 5..600 }?.let { model.goal = it }
        key == "aio.history.$user" -> model.history = model.account.withoutKnown(kitJson.decodeFromString<ActivityHistory>(value))
        key.startsWith("aio.media.$user.") -> {
            val id = key.removePrefix("aio.media.$user.")
            if (!id.matches(Regex("[0-9a-f]{32}"))) continue
            val record = runCatching { kitJson.decodeFromString<Position>(value) }.getOrNull() ?: continue
            val kind = model.library.find { it.id == id }?.kind ?: BookKind.ebook
            model.progress.save(id, kind, record.copy(at = 0))
        }
    }
    for (kind in listOf(BookKind.ebook, BookKind.comic, BookKind.manga, BookKind.audio)) {
        val prefix = "aio.reader.$user.${kind.rawValue}."
        if (values.keys.none { it.startsWith(prefix) }) continue
        fun native(web: String) = choices.getValue(web)[values[prefix + web]]
        val old = ReaderPaper.load(model, kind)
        old.copy(
            layout = native("spread") ?: old.layout, size = native("readZoom") ?: old.size,
            tone = native("paperTone") ?: old.tone, turn = native("turn") ?: old.turn,
            font = values[prefix + "textSize"]?.toIntOrNull()?.takeIf { it in listOf(14, 17, 20, 24) } ?: old.font,
            rtl = values[prefix + "readDirection"]?.let { it == "rtl" } ?: old.rtl,
            edges = values[prefix + "tapEdges"]?.let { it == "yes" } ?: old.edges,
            preload = values[prefix + "preload"]?.let { it == "on" } ?: old.preload,
        ).save(model, kind)
    }
    model.refreshPositions()
}

@Composable
fun BackupView(model: AppModel, insets: PaddingValues) {
    val context = LocalContext.current
    var message by remember { mutableStateOf<String?>(null) }
    val save = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("application/json")) { uri ->
        if (uri != null) try {
            checkNotNull(context.contentResolver.openOutputStream(uri, "wt")) { "Could not open the backup destination." }.use { it.write(export(model).encodeToByteArray()) }
            message = "Backup saved."
        } catch (e: Exception) { message = errorMessage(e) }
    }
    val open = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri != null) model.scope.launch {
            message = try {
                val bytes = checkNotNull(context.contentResolver.openInputStream(uri)) { "Could not open the backup file." }.use { it.readNBytes(8 * 1024 * 1024 + 1) }
                require(bytes.size <= 8 * 1024 * 1024) { "Invalid backup file." }
                restore(model, bytes.decodeToString())
                "Backup imported."
            } catch (e: CancellationException) { throw e } catch (e: Exception) { "Invalid backup file." }
        }
    }
    var confirmImport by remember { mutableStateOf(false) }
    var confirmClear by remember { mutableStateOf(false) }
    Page(insets, horizontal = 0) {
        item {
            FormSection {
                FormRow("Backup", subtitle = "Progress, history and settings", chevron = false) {
                    GlassButton({ save.launch("aiobooks-backup.json") }) { Text("Export") }
                }
                FormRow("Restore", chevron = false) {
                    GlassButton({ confirmImport = true }) { Text("Import") }
                }
                FormRow("History and statistics", chevron = false, divider = false) {
                    GlassButton({ confirmClear = true }) { Text("Clear", color = Theme.destructive) }
                }
            }
        }
        message?.let { item { Text(it, Modifier.padding(horizontal = 32.dp)) } }
    }
    if (confirmImport) ConfirmationDialog("Import backup?",
        "Progress, history and settings on this device are overwritten by the file.",
        listOf(BookAction("Import", destructive = true) {
            open.launch(arrayOf("application/json", "application/octet-stream"))
        })) { confirmImport = false }
    if (confirmClear) ConfirmationDialog("Clear history?",
        "Statistics and history are deleted on all your devices. Your reading positions stay.",
        listOf(BookAction("Clear", destructive = true) {
            model.scope.launch {
                message = try { model.account.clearActivity(); "History cleared." }
                catch (e: CancellationException) { throw e } catch (e: Exception) { if (model.expired(e)) null else errorMessage(e) }
            }
        })) { confirmClear = false }
}
