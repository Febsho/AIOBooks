package me.febsho.aiobooks.feature.settings

import me.febsho.aiobooks.feature.club.readUpTo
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

private val choices = mapOf(
    "spread" to mapOf("1" to "Single", "2" to "Double", "cover" to "Cover + pairs"),
    "readZoom" to mapOf("fit" to "Fit page", "width" to "Fit width", "large" to "Enlarge"),
    "paperTone" to mapOf("original" to "Original", "warm" to "Warm", "night" to "Night"),
    "turn" to mapOf("flip" to "flip", "fade" to "fade", "none" to "none"),
)

private fun export(model: AppModel): String {
    val user = model.profile.key
    return buildJsonObject {
        put("aio.prefs", kitJson.encodeToString(model.theme.prefs.copy(
            discoveryLanguage = model.saved.language, skipSilence = model.playback.skipSilence,
            onlineChapters = model.theme.prefs.onlineChapters ?: model.app.storage.getBoolean("aio.onlineChapters", true)
        )))
        put("sourceLanguage", model.theme.language)
        put("sourceLanguageFallback", model.theme.languageFallback)
        put("aio.goal.$user", model.goal.toString())
        put("aio.history.$user", kitJson.encodeToString(model.history))
        // The browser stores each reader control separately.
        for (kind in listOf(BookKind.ebook, BookKind.comic, BookKind.manga, BookKind.audio)) {
            val paper = model.preferences.value<ReaderPaper>("reader.${kind.rawValue}") ?: ReaderPaper.load(model, kind)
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
    val user = model.profile.key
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
        key == "sourceLanguageFallback" -> model.theme.languageFallback = value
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
        val paper = old.copy(
            layout = native("spread") ?: old.layout, size = native("readZoom") ?: old.size,
            automaticLayout = old.automaticLayout && native("spread") == null,
            tone = native("paperTone") ?: old.tone, turn = native("turn") ?: old.turn,
            font = values[prefix + "textSize"]?.toIntOrNull()?.takeIf { it in listOf(14, 17, 20, 24) } ?: old.font,
            rtl = values[prefix + "readDirection"]?.let { it == "rtl" } ?: old.rtl,
            edges = values[prefix + "tapEdges"]?.let { it == "yes" } ?: old.edges,
            preload = values[prefix + "preload"]?.let { it == "on" } ?: old.preload,
        )
        model.app.storage.edit().putString(ReaderPaper.key(model.accountID, kind),
            kitJson.encodeToString(ReaderPaper.serializer(), paper)).apply()
        model.preferences.change("reader.${kind.rawValue}", paper.shared(model.theme.prefs.turn))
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
                val bytes = checkNotNull(context.contentResolver.openInputStream(uri)) { "Could not open the backup file." }.use { it.readUpTo(8 * 1024 * 1024 + 1) }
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
