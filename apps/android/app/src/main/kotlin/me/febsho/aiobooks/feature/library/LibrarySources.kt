package me.febsho.aiobooks.feature.library

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import me.febsho.aiobooks.core.*
import me.febsho.aiobooks.design.*
import me.febsho.aiobooks.feature.catalog.ReviewView
import me.febsho.aiobooks.feature.catalog.SourceState
import me.febsho.aiobooks.feature.catalog.sourcePanel
import me.febsho.aiobooks.kit.*
import me.febsho.aiobooks.shell.Heading
import me.febsho.aiobooks.shell.Secondary

@Composable
fun LibrarySourcesSheet(model: AppModel, onDismiss: () -> Unit) {
    val item = model.streamPick ?: return
    var book by remember(item.id) { mutableStateOf<Book?>(null) }
    var error by remember(item.id) { mutableStateOf<String?>(null) }
    val state = remember(item.id) { SourceState() }
    var origin by remember(item.id) { mutableStateOf("") }
    var format by remember(item.id) { mutableStateOf("") }
    var quality by remember(item.id) { mutableStateOf("") }
    var uncertain by remember(item.id) { mutableStateOf(false) }
    var chapter by remember(item.id) { mutableStateOf("") }
    var reload by remember(item.id) { mutableIntStateOf(0) }
    var autoTried by remember(item.id) { mutableStateOf(false) }
    var review by remember(item.id) { mutableStateOf<me.febsho.aiobooks.feature.catalog.ReleaseRow?>(null) }
    val scope = rememberCoroutineScope()
    LaunchedEffect(item.id, model.offline, model.theme.language) {
        try {
            val found = model.client.libraryCatalog(item.id, model.theme.language, model.theme.languageFallback).book
            book = found
            if (found != null && model.theme.prefs.autoPickSource && !autoTried) {
                autoTried = true
                val result = model.client.play(
                    found.id, if (found.kind == BookKind.manga) BookKind.comic else found.kind,
                    model.theme.language, model.theme.languageFallback, repick = true)
                when {
                    result.itemId.isNotEmpty() -> {
                        model.refreshLibrary()
                        model.library.find { it.id == result.itemId }?.let { model.open(it, model.streamSource, model.streamBookmark) }
                            ?: run { model.refreshLibrary(); model.library.find { it.id == result.itemId }?.let { model.open(it, model.streamSource, model.streamBookmark) } }
                        onDismiss()
                    }
                    result.jobId.isNotEmpty() -> model.catalog.follow(result.jobId, model)
                    else -> Unit
                }
            }
        } catch (e: CancellationException) { throw e }
        catch (e: Exception) { if (!model.expired(e)) error = errorMessage(e) }
    }
    LaunchedEffect(book?.id, model.theme.language, chapter, reload, model.offline) {
        val current = book ?: return@LaunchedEffect
        if (!model.offline) state.find(current, model.theme.language, chapter, model)
    }
    BookSheet(onDismiss) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 8.dp),
            horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f).padding(end = 12.dp)) {
                Heading("Sources")
                Secondary(item.title)
            }
            GlassButton(onDismiss) { Text("Close") }
        }
        when {
            error != null -> Secondary(error!!, Modifier.padding(20.dp))
            book == null -> LoadingView("Looking up sources…")
            else -> LazyColumn(
                Modifier.fillMaxWidth().fillMaxHeight(0.92f).padding(horizontal = 20.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp)
            ) {
                sourcePanel(model, book!!, state, origin, { origin = it }, format, { format = it }, quality, { quality = it },
                    uncertain, { uncertain = it }, chapter, { chapter = if (chapter == it) "" else it },
                    rescan = { reload++ },
                    more = { scope.launch { state.more(book!!, model.theme.language, chapter, model) } },
                    review = { review = it }, heading = false)
            }
        }
    }
    review?.let { row ->
        val current = book ?: return@let
        ReviewView(model, current, row, if (row.isChapter) row.release?.lang.orEmpty() else model.theme.language) {
            review = null
        }
    }
    LaunchedEffect(model.router.media) { if (model.router.media != null) onDismiss() }
}
