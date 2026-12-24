package me.febsho.aiobooks.feature.club

import android.content.Context
import android.content.Intent
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.core.content.FileProvider
import java.io.File
import java.io.InputStream
import kotlin.math.ceil
import me.febsho.aiobooks.core.*
import me.febsho.aiobooks.design.*
import me.febsho.aiobooks.feature.settings.Field
import me.febsho.aiobooks.kit.*
import me.febsho.aiobooks.shell.*

/** Notes per book, one JSON file each, inside the account directory. */
class ClubStore(private val model: AppModel) {
    private val directory = File(model.directory, "club").apply { mkdirs() }
    var name: String
        get() = model.app.storage.getString("aio.club.name.${model.accountID}", "").orEmpty()
        set(value) { model.app.storage.edit().putString("aio.club.name.${model.accountID}", value).apply() }

    private fun file(book: ClubTitle) = File(directory, hash(book.key))
    fun notes(book: ClubTitle): ClubNotes = file(book).takeIf { it.isFile }
        ?.let { kitJson.decodeFromString(ClubNotes.serializer(), it.readText()) } ?: ClubNotes()
    fun update(book: ClubTitle, change: (ClubNotes) -> Unit): ClubNotes {
        val notes = notes(book).also(change)
        file(book).atomicWrite(kitJson.encodeToString(ClubNotes.serializer(), notes).encodeToByteArray())
        return notes
    }
    /** Imports a received file and returns the title it belongs to. */
    fun accept(input: InputStream): String {
        val data = input.readUpTo(ClubNotes.byteLimit + 1)
        if (data.size > ClubNotes.byteLimit) throw ClubError.large
        val book = ClubNotes.title(data)
        update(book) { it.merge(data, book) }
        return book.title
    }
}

/** InputStream.readNBytes needs Android 13. */
internal fun InputStream.readUpTo(limit: Int): ByteArray {
    val out = java.io.ByteArrayOutputStream()
    val buffer = ByteArray(8192)
    while (out.size() < limit) {
        val count = read(buffer, 0, minOf(buffer.size, limit - out.size()))
        if (count < 0) break
        out.write(buffer, 0, count)
    }
    return out.toByteArray()
}

val LibraryItem.club get() = ClubTitle(title, author, kind)

private fun share(context: Context, book: ClubTitle, data: ByteArray) {
    val folder = File(context.cacheDir, "share").apply { mkdirs() }
    val file = File(folder, "Book club.aioclub").apply { writeBytes(data) }
    val uri = FileProvider.getUriForFile(context, context.packageName + ".files", file)
    context.startActivity(Intent.createChooser(Intent(Intent.ACTION_SEND).setType("application/octet-stream")
        .putExtra(Intent.EXTRA_STREAM, uri).putExtra(Intent.EXTRA_SUBJECT, book.title)
        .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION), book.title))
}

/** position is (fraction of the book, label) of the reader or player, when opened from there. */
@Composable
fun ClubSheet(model: AppModel, book: ClubTitle, position: Pair<Double, String>?, onDismiss: () -> Unit) {
    val store = remember(model) { ClubStore(model) }
    var version by remember { mutableIntStateOf(0) }
    var draft by remember { mutableStateOf("") }
    var name by remember { mutableStateOf(store.name) }
    var failure by remember { mutableStateOf<String?>(null) }
    val context = LocalContext.current
    val notes = remember(version) { store.notes(book) }
    val furthest = maxOf(position?.first ?: 0.0,
        model.library.filter { it.club.key == book.key }.maxOfOrNull { model.positions[it.id]?.done ?: 0.0 } ?: 0.0)
    fun perform(action: () -> Unit) {
        failure = null
        try { action() } catch (e: Exception) { failure = e.message }
        version++
    }
    val import = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri != null) perform {
            context.contentResolver.openInputStream(uri)!!.use {
                val data = it.readUpTo(ClubNotes.byteLimit + 1)
                if (data.size > ClubNotes.byteLimit) throw ClubError.large
                store.update(book) { notes -> notes.merge(data, book) }
            }
        }
    }
    BookSheet(onDismiss) {
        Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Column(Modifier.padding(horizontal = 20.dp)) {
                Heading(book.title)
                if (book.author.isNotEmpty()) Secondary(book.author)
                failure?.let { Text(it, color = Theme.destructive) }
            }
            if (position != null) FormSection(header = position.second) {
                Column(Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Field("Write a note", draft) { draft = it.take(500) }
                    Secondary("${draft.length}/500")
                    GlassButton({ perform {
                        store.update(book) { it.add(draft.trim(), position.first, position.second) }
                        draft = ""
                    } }, enabled = draft.isNotBlank()) { Text("Add note") }
                }
            }
            FormSection(header = "Notes") {
                if (notes.entries.isEmpty())
                    FormRow("No notes yet", subtitle = "Add one from the reader or player, or import a friend’s notes.")
                notes.entries.sortedBy { it.note.progress }.forEach { entry ->
                    key(entry.id) {
                        SwipeActions(listOf(BookAction("Delete", destructive = true) {
                            perform { store.update(book) { it.delete(entry.id) } }
                        })) {
                            val visible = entry.visible(furthest)
                            FormRow(entry.sender ?: "You", icon = if (visible) null else Icons.Default.Lock,
                                subtitle = if (visible) "${entry.note.label}\n${entry.note.text}"
                                else "Unlocks at ${ceil(entry.note.progress * 100 - 1e-9).toInt()}%")
                        }
                    }
                }
            }
            FormSection(header = "Exchange notes") {
                FormRow("Import notes", icon = Icons.Default.FileOpen, onClick = { import.launch(arrayOf("*/*")) })
                Column(Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Field("Display name", name) { name = it.take(40); if (ClubNotes.validName(name)) store.name = name }
                    if (notes.entries.any { it.sender == null }) GlassButton(
                        { perform { share(context, book, notes.export(book, name)) } },
                        enabled = ClubNotes.validName(name)) { Text("Share my notes") }
                }
            }
        }
    }
}
