package me.febsho.aiobooks.feature.library

import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback
import me.febsho.aiobooks.feature.extras.popWhen
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import me.febsho.aiobooks.core.*
import me.febsho.aiobooks.design.*
import me.febsho.aiobooks.feature.settings.Field
import me.febsho.aiobooks.kit.*
import me.febsho.aiobooks.shell.*

internal val starColor = Color(0xffffcc00)

/** A dropdown with a search field, for lists too long for a menu. */
@Composable
internal fun SearchPicker(title: String, options: List<String>, selected: String = "", label: (String) -> String = { it },
                          note: (String) -> String = { "" }, enabled: Boolean = true, pick: (String) -> Unit) {
    var open by remember { mutableStateOf(false) }
    GlassButton({ open = true }, Modifier.fillMaxWidth(), enabled = enabled) {
        Text(if (selected.isEmpty()) title else label(selected), Modifier.weight(1f))
        Icon(Icons.Default.UnfoldMore, null, Modifier.size(18.dp))
    }
    if (open) BookSheet({ open = false }) {
        var query by remember { mutableStateOf("") }
        val shown = options.filter { query.isBlank() || label(it).contains(query.trim(), true) }
        Column(Modifier.padding(horizontal = 16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Heading(title)
            Field("Search", query) { query = it }
        }
        LazyColumn(Modifier.fillMaxWidth().weight(1f, fill = false), contentPadding = PaddingValues(16.dp)) {
            items(shown, key = { it }) { option ->
                Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).clickable { open = false; pick(option) },
                    verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Text(label(option))
                        note(option).takeIf { it.isNotEmpty() }?.let { Secondary(it) }
                    }
                    if (option == selected) Icon(Icons.Default.Check, "Selected")
                }
            }
            if (shown.isEmpty()) item { Secondary("Nothing found") }
        }
    }
}

@Composable
internal fun StarRow(model: AppModel, item: LibraryItem, title: String? = "Your rating") {
    val stars = model.saved.rating(item)
    val haptics = LocalHapticFeedback.current
    Row(verticalAlignment = Alignment.CenterVertically) {
        title?.let { Secondary(it, Modifier.padding(end = 8.dp)) }
        for (value in 1..5) Box(Modifier.size(38.dp, 44.dp).clickable(enabled = !model.offline) {
            model.saved.rate(item, if (value == stars) 0 else value)
            haptics.performHapticFeedback(HapticFeedbackType.LongPress)
        }, contentAlignment = Alignment.Center) {
            Icon(if (value <= stars) Icons.Default.Star else Icons.Default.StarBorder,
                if (value == stars) "Remove rating" else "Rate $value of 5",
                Modifier.popWhen(if (value <= stars) stars else 0),
                tint = if (value <= stars) starColor else Color.White.copy(alpha = .5f))
        }
    }
}

@Composable
internal fun RatingSheet(model: AppModel, item: LibraryItem, close: () -> Unit) {
    BookAlert("Rate", item.title, close, listOf(BookAction("Done") {})) { StarRow(model, item, null) }
}

/** An empty name takes the titles out of their folder. */
internal fun AppModel.placeInFolder(items: List<String>, name: String) {
    scope.launch {
        try {
            client.place(items, name)
            refreshLibrary()
        } catch (e: CancellationException) { throw e }
        catch (e: Exception) { report(e) }
    }
}

internal fun AppModel.moveInFolder(folder: MangaSeries, index: Int, step: Int) {
    scope.launch {
        try {
            val items = folder.chapters.toMutableList()
            val next = index + step
            if (index !in items.indices || next !in items.indices) return@launch
            val swap = items[index]
            items[index] = items[next]
            items[next] = swap
            client.orderFolder(folder.id, items)
            refreshLibrary()
        } catch (e: CancellationException) { throw e }
        catch (e: Exception) { report(e) }
    }
}

/** Puts one title into an own folder, or takes it out again. */
@Composable
internal fun FolderSheet(model: AppModel, item: LibraryItem, close: () -> Unit) {
    var name by remember { mutableStateOf("") }
    val current = model.mangaFolders.firstOrNull { item.id in it.chapters }
    BookSheet(close) {
        LazyColumn(contentPadding = PaddingValues(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            item {
                Heading("Folder for ${item.title}")
                Field("New folder name", name) { name = it }
                GlassButton({ model.placeInFolder(listOf(item.id), name.trim()); close() },
                    enabled = name.isNotBlank()) { Text("Create folder") }
            }
            items(model.mangaFolders.filter { it.titles }, key = { it.id }) { folder ->
                FormRow(folder.title, chevron = false,
                    onClick = { model.placeInFolder(listOf(item.id), folder.title); close() }) {
                    if (folder.id == current?.id) Icon(Icons.Default.Check, "Current folder")
                }
            }
            if (current?.titles == true) item {
                GlassButton({ model.placeInFolder(listOf(item.id), ""); close() }) { Text("Remove from folder") }
            }
        }
    }
}

@Composable
internal fun RenameFolderDialog(model: AppModel, folder: MangaSeries, close: () -> Unit) {
    var name by remember { mutableStateOf(folder.title) }
    BookAlert("Rename folder", null, close, listOf(
        BookAction("Rename") { if (name.isNotBlank()) model.placeInFolder(folder.chapters, name.trim()) },
        BookAction("Cancel") {})) { Field("Folder name", name) { name = it } }
}

internal fun AppModel.showSeriesDetails(folder: MangaSeries) {
    scope.launch {
        try { router.detail(client.seriesDetails(folder.id)) }
        catch (e: CancellationException) { throw e }
        catch (e: Exception) { report(e) }
    }
}

internal fun AppModel.markAllRead(chapters: List<LibraryItem>) {
    scope.launch {
        try {
            chapters.filterNot { positions[it.id].chapterRead() }.forEach {
                progress.save(it.id, it.kind, Position(done = 1.0, fileDone = false))
            }
            refreshPositions()
            if (!offline) progress.flush()
        } catch (e: CancellationException) { throw e }
        catch (e: Exception) { report(e) }
    }
}

/** Long press on a folder, before the chapters are chosen. */
internal fun AppModel.seriesActions(folder: MangaSeries, chapters: List<LibraryItem>, rename: () -> Unit): List<BookAction> =
    listOfNotNull(
        continueChapter(chapters) { positions[it.id] }?.let { next ->
            BookAction("Continue reading", Icons.Default.MenuBook) { open(next) }
        },
        BookAction(if (folder.titles) "Show titles" else "Show chapters", Icons.Default.List) {
            router.push(Route.mangaSeries(folder))
        },
        BookAction("Series details", Icons.Default.Info) { showSeriesDetails(folder) }.takeIf { !folder.titles && !offline },
        BookAction("Mark all read", Icons.Default.CheckCircle) { markAllRead(chapters) },
        BookAction("Rename folder", Icons.Default.Edit) { rename() }.takeIf { folder.titles && !offline },
        BookAction("Remove folder", Icons.Default.FolderOff, destructive = true) {
            placeInFolder(folder.chapters, "")
        }.takeIf { folder.titles && !offline },
    )
