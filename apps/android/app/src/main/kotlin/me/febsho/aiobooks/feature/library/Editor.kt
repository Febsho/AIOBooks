package me.febsho.aiobooks.feature.library

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.ImageDecoder
import android.net.Uri
import android.util.Base64
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.TextField
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import java.io.ByteArrayOutputStream
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import me.febsho.aiobooks.core.*
import me.febsho.aiobooks.design.*
import me.febsho.aiobooks.feature.catalog.MenuPicker
import me.febsho.aiobooks.feature.settings.Field
import me.febsho.aiobooks.kit.*
import me.febsho.aiobooks.shell.*

private val fields = listOf(
    "title" to "Title", "subtitle" to "Subtitle", "authors" to "Authors", "narrators" to "Narrators",
    "series" to "Series", "genres" to "Genres", "tags" to "Tags", "description" to "Description",
    "publisher" to "Publisher", "publishedYear" to "Year", "pages" to "Page count", "language" to "Language",
    "isbn" to "ISBN", "asin" to "ASIN",
)
private val providers = listOf("Auto", "Audible", "Audible DE", "Open Library", "Apple Books", "AniList")

/** A picked cover as a data URL small enough for the server, at most 45,000 characters. */
internal fun compress(context: android.content.Context, uri: Uri): Pair<String, ImageBitmap>? = runCatching {
    val size = context.contentResolver.openAssetFileDescriptor(uri, "r")?.use { it.length } ?: -1
    require(size <= 16_000_000)
    require(context.contentResolver.getType(uri) in listOf("image/jpeg", "image/png", "image/webp"))
    var limit = 900
    while (limit > 0) {
        val bitmap = ImageDecoder.decodeBitmap(ImageDecoder.createSource(context.contentResolver, uri)) { decoder, info, _ ->
            val largest = maxOf(info.size.width, info.size.height)
            if (largest > limit) decoder.setTargetSize(info.size.width * limit / largest, info.size.height * limit / largest)
            decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
        }
        val bytes = ByteArrayOutputStream().also { bitmap.compress(Bitmap.CompressFormat.JPEG, 86, it) }.toByteArray()
        val encoded = "data:image/jpeg;base64," + Base64.encodeToString(bytes, Base64.NO_WRAP)
        if (encoded.length <= 45_000) return encoded to bitmap.asImageBitmap()
        limit = limit * 4 / 5
    }
    null
}.getOrNull()

private fun merge(mine: String, theirs: String, paragraph: Boolean): String {
    val seen = mutableSetOf<String>()
    val separator = if (paragraph) "\n\n" else ","
    return (mine.split(separator) + theirs.split(separator)).map { it.trim() }
        .filter { it.isNotEmpty() && seen.add(it.lowercase()) }.joinToString(if (paragraph) "\n\n" else ", ")
}

@Composable
fun MetadataEditorView(model: AppModel, itemID: String, insets: PaddingValues) {
    val context = LocalContext.current
    val item = model.library.find { it.id == itemID }
    var original by remember(itemID) { mutableStateOf<Map<String, String>>(emptyMap()) }
    val draft = remember(itemID) { mutableStateMapOf<String, String>() }
    var query by remember(itemID) { mutableStateOf(item?.title.orEmpty()) }
    var provider by remember { mutableStateOf("Auto") }
    var status by remember { mutableStateOf("Loading …") }
    var rows by remember { mutableStateOf<List<MetadataMatch>>(emptyList()) }
    var index by remember { mutableIntStateOf(0) }
    var chosen by remember { mutableStateOf<String?>(null) }
    var upload by remember { mutableStateOf<Pair<String, ImageBitmap>?>(null) }
    var busy by remember { mutableStateOf(true) }
    var loaded by remember(itemID) { mutableStateOf(false) }
    val match = rows.getOrNull(index)
    val candidate = upload?.first ?: match?.cover?.takeIf { it.isNotEmpty() }

    fun run(note: String, block: suspend () -> Unit) {
        busy = true
        status = note
        model.scope.launch {
            try { block() }
            catch (e: CancellationException) { throw e }
            catch (e: Exception) { if (!model.expired(e)) status = errorMessage(e) }
            finally { busy = false }
        }
    }
    suspend fun lookup() {
        status = "Looking for editions …"
        rows = model.client.lookupMetadata(itemID, provider, query, item?.kind).rows
        index = 0
        chosen = null
        upload = null
        status = if (rows.isEmpty()) "No matches. Try another title or provider." else "Compare each field before saving."
    }
    fun load() {
        if (item == null) { busy = false; status = "Title not found in My Library."; return }
        run("Loading …") {
            val local = model.client.readMetadata(itemID)
            original = mapOf("title" to item.title, "authors" to item.author) + local.values
            draft.clear()
            draft.putAll(original)
            loaded = true
            lookup()
        }
    }
    LaunchedEffect(itemID) { load() }
    val pick = rememberLauncherForActivityResult(ActivityResultContracts.GetContent()) { uri ->
        if (uri != null) run("Loading …") {
            val result = withContext(Dispatchers.IO) { compress(context, uri) }
            if (result != null) {
                upload = result
                chosen = result.first
                status = "Selected ✓"
            } else status = "Choose a JPEG, PNG or WebP under 16 MB."
        }
    }
    fun save() = run("Loading …") {
        val changes = draft.filter { it.value != original[it.key].orEmpty() }.mapValues { it.value.trim() }
        model.client.saveMetadata(itemID, changes, chosen)
        item?.let { model.covers.invalidate(it.cover) }
        model.router.pop()
        model.refreshLibrary()
    }

    Page(insets) {
        item {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                if (busy) LoadingView(status) else Secondary(status)
                if (!loaded && !busy) GlassButton({ load() }) { Text("Retry") }
                if (loaded) {
                    Field("Title to match", query) { query = it }
                    MenuPicker("Provider", provider, providers.map { it to it }) { provider = it }
                    GlassButton({ run("Looking for editions …") { lookup() } }, enabled = !busy) { Text("Match") }
                    if (rows.isNotEmpty()) MenuPicker("Matching edition", "$index", rows.mapIndexed { i, row ->
                        "$i" to (listOf(row.provider.ifEmpty { provider }) +
                            listOfNotNull(row.values["title"], row.values["authors"], row.values["publishedYear"]))
                            .filter { it.isNotEmpty() }.joinToString(" · ")
                    }) { index = it.toInt(); chosen = null; upload = null }
                }
                Secondary("Changes apply to everyone who has this title.")
            }
        }
        if (loaded && item != null) {
            item("cover") {
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Row(Modifier.fillMaxWidth(), Arrangement.SpaceBetween, Alignment.Top) {
                        Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(8.dp)) {
                            model.Cover(item.cover, item.title, item.author, item.kind, Modifier.width(120.dp))
                            GlassButton({ chosen = null }, enabled = !busy) { Text("Keep mine") }
                        }
                        if (candidate != null) Column(horizontalAlignment = Alignment.CenterHorizontally,
                            verticalArrangement = Arrangement.spacedBy(8.dp)) {
                            val own = upload
                            if (own != null) Image(own.second, null, Modifier.width(120.dp))
                            else model.Cover(candidate, match?.values?.get("title").orEmpty(), "", item.kind, Modifier.width(120.dp))
                            GlassButton({ chosen = candidate }, enabled = !busy) {
                                Text(if (chosen == candidate) "Selected ✓" else "Use cover")
                            }
                        }
                    }
                    GlassButton({ pick.launch("image/*") }, enabled = !busy) { Text("Choose cover from device") }
                }
            }
            fields.forEach { (key, name) ->
                item(key) {
                    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                        TextField(draft[key].orEmpty(), { draft[key] = it }, Modifier.fillMaxWidth(),
                            shape = me.febsho.aiobooks.feature.settings.FieldShape,
                            colors = me.febsho.aiobooks.feature.settings.fieldColors(),
                            enabled = !busy, label = { Text(name) })
                        val value = match?.values?.get(key)?.takeIf { it.isNotEmpty() }
                        if (value != null) SelectionContainer { Secondary(value) }
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            GlassButton({ draft[key] = original[key].orEmpty() }, enabled = !busy) { Text("Keep mine") }
                            if (value != null) {
                                GlassButton({ draft[key] = value }, enabled = !busy) { Text("Use") }
                                if (key in listOf("authors", "narrators", "series", "genres", "tags", "description"))
                                    GlassButton({ draft[key] = merge(draft[key].orEmpty(), value, key == "description") },
                                        enabled = !busy) { Text("Merge") }
                            }
                        }
                    }
                }
            }
            item { GlassButton({ save() }, prominent = true, enabled = !busy) { Text("Save changes") } }
        }
    }
}
