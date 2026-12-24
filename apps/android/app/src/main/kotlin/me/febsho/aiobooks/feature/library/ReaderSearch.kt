package me.febsho.aiobooks.feature.library

import androidx.compose.foundation.Image
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.rememberLazyGridState
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.ColorFilter
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.*
import me.febsho.aiobooks.core.*
import me.febsho.aiobooks.design.*
import me.febsho.aiobooks.kit.*
import me.febsho.aiobooks.shell.*

@Composable
internal fun ReaderSearchSheet(
    model: AppModel, item: LibraryItem, file: Int, count: Int, options: ReaderOptions,
    jump: (Int) -> Unit, close: () -> Unit,
) {
    var term by remember { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }
    var result by remember { mutableStateOf<ReaderSearch?>(null) }
    var error by remember { mutableStateOf<String?>(null) }
    var retry by remember { mutableIntStateOf(0) }
    LaunchedEffect(term, retry, model.offline) {
        result = null
        error = null
        busy = false
        val query = term.trim()
        if (query.length < 2) return@LaunchedEffect
        busy = true
        delay(300)
        try {
            if (!model.offline) {
                try { result = model.client.readerSearch(item.id, file, query, options.layout) }
                catch (e: ClientError.http) { if (e.status !in listOf(404, 415)) throw e }
            }
            if (result == null) {
                val local = model.local(item.id)
                val hits = mutableListOf<SearchHit>()
                for (page in 0 until count) {
                    ensureActive()
                    val data = local?.page(file, page) ?: if (!model.offline)
                        model.client.readerPage(item.id, file, page, options.copy(inline = false)) else break
                    hits += pageSearch(data.text, query, page)
                    if (hits.size > 100) break
                    yield()
                }
                result = ReaderSearch(hits.take(100), hits.size > 100)
            }
        } catch (e: CancellationException) { throw e }
        catch (e: Exception) { if (!model.expired(e)) error = errorMessage(e) }
        finally { busy = false }
    }
    BookSheet(close) {
        Column(Modifier.padding(20.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Heading("Search in book")
            SearchField(term, { term = it.take(100) }, "Enter at least two characters")
        }
        LazyColumn {
            if (busy) item { LoadingView("Searching…") }
            error?.let { item { ErrorView(it) { retry++ } } }
            result?.let { found ->
                if (found.hits.isEmpty()) item { Secondary("No matches found.", Modifier.padding(20.dp)) }
                items(found.hits) { hit ->
                    FormRow("Page ${hit.page + 1}", subtitle = "${hit.before}${hit.match}${hit.after}",
                        onClick = { jump(hit.page); close() })
                }
                if (found.more) item { Secondary("Refine your search to see more results.", Modifier.padding(20.dp)) }
            }
        }
    }
}

@Composable
internal fun ReaderThumbnails(count: Int, current: Int, tone: ColorFilter?,
                              load: suspend (Int) -> ImageBitmap?, choose: (Int) -> Unit) {
    val state = rememberLazyGridState(initialFirstVisibleItemIndex = current.coerceIn(0, maxOf(0, count - 1)))
    LazyVerticalGrid(GridCells.Adaptive(104.dp), state = state, contentPadding = PaddingValues(16.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        items(count) { page ->
            val image by produceState<ImageBitmap?>(null, page) { value = load(page) }
            GlassSurface(Modifier.fillMaxWidth().clickable { choose(page) },
                shape = androidx.compose.foundation.shape.RoundedCornerShape(12.dp),
                tint = if (page == current) LocalAccent.current.copy(alpha = .28f) else androidx.compose.ui.graphics.Color.Transparent) {
                Column(Modifier.padding(6.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                    Box(Modifier.fillMaxWidth().height(104.dp), contentAlignment = Alignment.Center) {
                        image?.let { Image(it, null, Modifier.fillMaxSize(), contentScale = ContentScale.Fit, colorFilter = tone) }
                    }
                    Text("Page ${page + 1}", style = Theme.caption, color = if (page == current) LocalAccent.current else androidx.compose.ui.graphics.Color.White)
                }
            }
        }
    }
}
