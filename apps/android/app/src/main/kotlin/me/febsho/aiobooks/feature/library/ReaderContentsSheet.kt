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
class ReaderIndex(val model: AppModel, val item: LibraryItem, val file: Int) {
    private val ext = item.files.getOrNull(file)?.ext.orEmpty().lowercase().trim('.')
    var starts by mutableStateOf<Map<Int, String>>(emptyMap())
        private set
    var indexing by mutableStateOf(false)
        private set
    var failed by mutableStateOf(false)
        private set
    var scanned by mutableIntStateOf(0)
        private set
    private var contents = ReaderContents()
    private var archived = false

    val showFiles = item.files.size > 1 || item.files.firstOrNull()?.let { ReaderContents.fileChapter(it.name) } != null
    fun hasContents(count: Int) = showFiles || starts.isNotEmpty() || indexing || failed || (ext != "cbz" && scanned < count)
    fun fileTitle(i: Int) = item.files[i].name.substringBeforeLast('.').ifEmpty { "File ${i + 1}" }

    suspend fun archive(count: Int) {
        if (archived || model.offline || ext !in listOf("cbz", "epub")) return
        val path = item.files.getOrNull(file)?.url ?: return
        indexing = true
        failed = false
        try {
            contents = ReaderContents.archive(ext == "cbz", count) { model.client.resource(path, "bytes=$it").data }
            starts = contents.starts
            archived = true
        } catch (e: CancellationException) { throw e } catch (e: Exception) { failed = true
        } finally { indexing = false }
    }

    suspend fun scan(count: Int) {
        if (ext == "cbz") return
        val local = model.local(item.id)
        failed = false
        try {
            while (scanned < count) {
                currentCoroutineContext().ensureActive()
                val n = scanned
                val data = local?.page(file, n) ?: model.client.readerPage(item.id, file, n, ReaderOptions(inline = false))
                val title = contents.heading(data.text)
                if (title != null && starts[n - 1] != title) starts = starts + (n to title)
                scanned++
                yield()
            }
        } catch (e: CancellationException) { throw e } catch (e: Exception) { failed = true }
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
                FormRow(title, chevron = false, onClick = { jump(file, page); onDismiss() }) {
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
                                index.scanned < count && index.item.files[i].ext.lowercase().trim('.') != "cbz" -> {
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
