package me.febsho.aiobooks.feature.library

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Check
import androidx.compose.material3.Icon
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.*
import me.febsho.aiobooks.core.*
import me.febsho.aiobooks.design.*
import me.febsho.aiobooks.kit.*
import me.febsho.aiobooks.shell.*

/** Chapter starts of the open file, from the archive's own navigation or from page headings. */
@Stable
class ReaderIndex(val model: AppModel, val item: LibraryItem, val file: Int, private val layout: String? = null) {
    private val ext = item.files.getOrNull(file)?.ext.orEmpty().lowercase().trim('.')
    var starts by mutableStateOf<Map<Int, String>>(emptyMap())
        private set
    var levels by mutableStateOf<Map<Int, Int>>(emptyMap())
        private set
    var indexing by mutableStateOf(false)
        private set
    var scanning by mutableStateOf(false)
        private set
    var failed by mutableStateOf(false)
        private set
    var scanned by mutableIntStateOf(0)
        private set
    private var contents = ReaderContents()
    private var archived = false
    private var serverContents = false

    val showFiles = item.files.size > 1 || item.files.firstOrNull()?.let { ReaderContents.fileChapter(it.name) } != null
    private fun canScan(count: Int) = !serverContents && ext != "cbz" && scanned < count &&
        (!model.offline || model.local(item.id) != null)
    fun hasContents(count: Int) = showFiles || starts.isNotEmpty() || indexing || scanning || failed || canScan(count)
    fun fileTitle(i: Int) = item.files[i].name.substringBeforeLast('.').ifEmpty { "File ${i + 1}" }

    suspend fun archive(count: Int) {
        if (archived) return
        val path = item.files.getOrNull(file)?.url ?: return
        indexing = true
        failed = false
        try {
            val finished = withTimeoutOrNull(30_000) {
                try {
                    val local = model.local(item.id)?.contents(file)
                    if (local == null && model.offline) return@withTimeoutOrNull true
                    val response = local ?: model.client.readerContents(item.id, file, layout)
                    if (local == null) try { model.local(item.id)?.cacheContents(file, response) }
                    catch (e: CancellationException) { throw e } catch (_: java.io.IOException) { }
                    val chapters = response.chapters.filter { it.page in 0 until count }.distinctBy { it.page }
                    starts = chapters.associate { it.page to it.title }
                    levels = chapters.associate { it.page to it.level.coerceIn(0, 3) }
                    serverContents = true
                    archived = true
                    scanned = count
                    return@withTimeoutOrNull true
                } catch (e: ClientError.http) {
                    if (e.status != 404) throw e
                }
                if (ext in listOf("cbz", "epub")) {
                    contents = ReaderContents.archive(ext == "cbz", count) { model.client.resource(path, "bytes=$it").data }
                    starts = contents.starts
                    archived = true
                }
                true
            }
            if (finished == null) failed = true
        } catch (e: CancellationException) { throw e }
        catch (_: Exception) { failed = true }
        finally { indexing = false }
    }

    suspend fun scan(count: Int) {
        while (indexing) delay(50)
        if (!canScan(count) || scanning) return
        val local = model.local(item.id)
        failed = false
        scanning = true
        try {
            val finished = withTimeoutOrNull(30_000) {
                while (scanned < count) {
                    currentCoroutineContext().ensureActive()
                    val n = scanned
                    val data = local?.page(file, n) ?: if (!model.offline) {
                        model.client.readerPage(item.id, file, n, ReaderOptions(inline = false, layout = layout))
                    } else error("This page is unavailable offline.")
                    val title = contents.heading(data.text)
                    if (title != null && starts[n - 1] != title) starts = starts + (n to title)
                    scanned++
                    yield()
                }
                true
            }
            if (finished == null) failed = true
        } catch (e: CancellationException) { throw e }
        catch (_: Exception) { failed = true }
        finally { scanning = false }
    }
}

@Composable
fun ContentsSheet(index: ReaderIndex, page: Int, count: Int, jump: (file: Int, page: Int) -> Unit, onDismiss: () -> Unit) {
    var retry by remember(index) { mutableIntStateOf(0) }
    LaunchedEffect(index, count, retry) {
        if (retry > 0) index.archive(count)
        index.scan(count)
    }
    val current = index.starts.keys.filter { it <= page }.maxOrNull()
    BookSheet(onDismiss) {
        LazyColumn(Modifier.fillMaxWidth()) {
            item { Box(Modifier.padding(20.dp, 8.dp)) { Heading("Chapters") } }
            @Composable fun row(title: String, file: Int, page: Int, selected: Boolean) =
                FormRow(title, modifier = Modifier.padding(start = (index.levels[page] ?: 0).times(9).dp),
                    chevron = false, onClick = { jump(file, page); onDismiss() }) {
                    if (selected) Icon(Icons.Default.Check, "Selected")
                }
            index.item.files.indices.forEach { i ->
                if (index.showFiles) item { row(index.fileTitle(i), i, 0, i == index.file && current == null) }
                if (i == index.file) {
                    index.starts.keys.sorted().forEach { n ->
                        item { row(index.starts[n].orEmpty(), i, n, current == n) }
                    }
                    item {
                        Column(Modifier.padding(20.dp, 8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                            when {
                                index.indexing -> Secondary("Reading contents…")
                                index.failed -> {
                                    Secondary("Some chapter information is unavailable.")
                                    GlassButton({ retry++ }) { androidx.compose.material3.Text("Retry") }
                                }
                                index.scanning -> {
                                    Secondary("Looking for headings…")
                                    LinearProgressIndicator({ index.scanned.toFloat() / maxOf(1, count) }, Modifier.fillMaxWidth())
                                }
                                !index.hasContents(count) -> Secondary("No chapters found.")
                            }
                        }
                    }
                }
            }
        }
    }
}
