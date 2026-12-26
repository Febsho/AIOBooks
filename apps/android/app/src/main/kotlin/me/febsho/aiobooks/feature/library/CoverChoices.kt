package me.febsho.aiobooks.feature.library

import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Image
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.FolderOpen
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import me.febsho.aiobooks.core.*
import me.febsho.aiobooks.design.*
import me.febsho.aiobooks.feature.settings.Field
import me.febsho.aiobooks.kit.*
import me.febsho.aiobooks.shell.*

@Composable
internal fun CoverChoices(model: AppModel, id: String, title: String, author: String, kind: BookKind, path: String,
                          series: Boolean = false, affected: List<String> = emptyList(),
                          members: List<LibraryItem> = emptyList(), close: () -> Unit) {
    val scope = rememberCoroutineScope()
    val context = LocalContext.current
    var candidates by remember { mutableStateOf<List<CoverCandidate>?>(null) }
    var error by remember { mutableStateOf<String?>(null) }
    var search by remember { mutableIntStateOf(0) }
    var saving by remember { mutableStateOf(false) }
    LaunchedEffect(search) {
        try {
            error = null
            candidates = model.client.searchCovers(id, series)
        } catch (e: CancellationException) { throw e }
        catch (e: Exception) { if (!model.expired(e)) error = errorMessage(e) }
    }
    fun choose(candidate: String?) {
        if (saving || model.offline || model.needsSignIn) return
        saving = true
        scope.launch {
            try {
                model.client.chooseCover(id, candidate, series)
                (listOf(path) + affected).distinct().forEach { model.covers.invalidate(it) }
                close()
            } catch (e: CancellationException) { throw e }
            catch (e: Exception) { if (!model.expired(e)) error = errorMessage(e) }
            finally { saving = false }
        }
    }
    fun saveCover(block: suspend () -> Unit) {
        if (saving || model.offline || model.needsSignIn) return
        saving = true
        scope.launch {
            try {
                block()
                (listOf(path) + affected).distinct().forEach { model.covers.invalidate(it) }
                close()
            } catch (e: CancellationException) { throw e }
            catch (e: Exception) { if (!model.expired(e)) error = errorMessage(e) }
            finally { saving = false }
        }
    }
    val pick = rememberLauncherForActivityResult(ActivityResultContracts.GetContent()) { uri ->
        if (uri == null) return@rememberLauncherForActivityResult
        saveCover {
            val encoded = withContext(Dispatchers.IO) { compress(context, uri)?.first }
                ?: error("Choose a JPEG, PNG or WebP under 16 MB.")
            model.client.uploadSeriesCover(id, encoded)
        }
    }
    BookSheet({ if (!saving) close() }) {
        LazyVerticalGrid(GridCells.Adaptive(116.dp), contentPadding = PaddingValues(16.dp),
            horizontalArrangement = Arrangement.spacedBy(12.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            item(span = { GridItemSpan(maxLineSpan) }) {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Heading("Choose a cover")
                    GlassButton({ choose(null) }, enabled = !saving && !model.offline) { Text("Reset cover") }
                    if (series) GlassButton({ pick.launch("image/*") }, enabled = !saving && !model.offline) {
                        Text("Choose a logo or picture")
                    }
                    error?.let {
                        Secondary(it)
                        GlassButton({ candidates = null; search++ }, enabled = !saving) { Text("Retry search") }
                    }
                    if (candidates == null && error == null) LoadingView("Searching for covers…")
                    if (candidates?.isEmpty() == true) Secondary("No matching covers found.")
                    if (members.isNotEmpty()) Secondary("From a title in this folder")
                }
            }
            items(members, key = { "member-" + it.id }) { member ->
                Column(Modifier.clickable(enabled = !saving && !model.offline) {
                    saveCover { model.client.chooseSeriesMemberCover(id, member.id) }
                }, verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    model.Cover(member.cover, member.title, member.author, member.kind, Modifier.fillMaxWidth(),
                        ratio = .70f, pixelLimit = 450)
                    Text(member.title, style = Theme.bookCaption, maxLines = 2)
                }
            }
            items(candidates.orEmpty(), key = { it.id }) { candidate ->
                Column(Modifier.clickable(enabled = !saving && !model.offline) { choose(candidate.id) },
                    verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    model.Cover(candidate.cover, title, author, kind, Modifier.fillMaxWidth(), ratio = .70f, pixelLimit = 450)
                    Text(candidate.provider, style = Theme.bookCaption)
                    Secondary("${candidate.width} × ${candidate.height}")
                }
            }
        }
    }
}

@Composable
internal fun ChapterCoverPicker(model: AppModel, item: LibraryItem, close: () -> Unit) {
    val scope = rememberCoroutineScope()
    val local = model.local(item.id)
    val online = !model.offline && !model.needsSignIn
    val current = model.chapterCovers.pending[item.id]
    var file by remember(item.id) { mutableIntStateOf(current?.file ?: 0) }
    var page by remember(item.id, file) { mutableStateOf(((current?.page ?: 0) + 1).toString()) }
    var count by remember(item.id, file) { mutableIntStateOf(0) }
    var checkedPage by remember(item.id, file) { mutableIntStateOf(-1) }
    var preview by remember(item.id, file) { mutableStateOf<ImageBitmap?>(null) }
    var error by remember { mutableStateOf<String?>(null) }
    var saving by remember { mutableStateOf(false) }
    val index = page.toIntOrNull()?.takeIf { it > 0 }?.minus(1)
    LaunchedEffect(item.id, file, index, online, local) {
        checkedPage = -1
        preview = null
        error = null
        if (index == null || item.files.isEmpty() || count > 0 && index >= count) return@LaunchedEffect
        kotlinx.coroutines.delay(250)
        try {
            val result = if (online) model.client.readerPage(item.id, file, index, ReaderOptions(width = 480))
                else local?.page(file, index) ?: return@LaunchedEffect
            count = result.count
            val bytes = result.inlineImage ?: if (online)
                model.client.readerImage(item.id, file, index, ReaderOptions(width = 480)).data else null
            preview = bytes?.let { withContext(Dispatchers.IO) { model.covers.thumbnail(it, 480) } }
            if (preview != null) checkedPage = index else error = "This page has no preview."
        } catch (e: CancellationException) { throw e }
        catch (e: Exception) { if (!model.expired(e)) error = errorMessage(e) }
    }
    fun save(selected: Int?) {
        if (saving || !online && local == null) return
        saving = true
        scope.launch {
            try {
                model.chapterCovers.choose(item, if (selected == null) 0 else file, selected)
                close()
            } catch (e: CancellationException) { throw e }
            catch (e: Exception) { if (!model.expired(e)) error = errorMessage(e) }
            finally { saving = false }
        }
    }
    BookSheet({ if (!saving) close() }) {
        Column(Modifier.verticalScroll(rememberScrollState()).padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Heading("Pick a cover page")
            if (item.files.size > 1) {
                GlassMenuButton(Icons.Default.FolderOpen, "Choose file", item.files.mapIndexed { i, part ->
                    BookAction(part.name, checked = i == file) { if (!saving) file = i }
                })
                Secondary(item.files.getOrNull(file)?.name.orEmpty())
            }
            Field(if (count > 0) "Page (1–$count)" else "Page number", page, number = true) { page = it }
            preview?.let { Image(it, "Cover preview", Modifier.heightIn(max = 240.dp).align(Alignment.CenterHorizontally)) }
            error?.let { Secondary(it) }
            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                GlassButton({ save(index) }, prominent = true, enabled = !saving && index == checkedPage) {
                    Text("Use this page")
                }
                GlassButton({ save(null) }, enabled = !saving && (online || local != null)) { Text("Reset page choice") }
            }
        }
    }
}
