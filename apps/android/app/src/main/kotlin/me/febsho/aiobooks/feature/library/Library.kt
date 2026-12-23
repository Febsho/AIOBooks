package me.febsho.aiobooks.feature.library

import androidx.compose.ui.unit.sp
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.draw.clip
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.background
import androidx.compose.material3.Icon
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.grid.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.launch
import me.febsho.aiobooks.core.*
import me.febsho.aiobooks.design.*
import me.febsho.aiobooks.kit.*
import me.febsho.aiobooks.feature.catalog.WishlistShelf
import me.febsho.aiobooks.shell.*

private val kinds = listOf<BookKind?>(null, BookKind.audio, BookKind.ebook, BookKind.comic, BookKind.manga)

@Composable
fun LibraryView(model: AppModel, insets: PaddingValues) {
    var kind by remember(model.router.libraryVisit) { mutableStateOf(model.router.libraryKind) }
    var query by remember { mutableStateOf("") }
    var downloaded by remember(model.router.libraryVisit) { mutableStateOf(false) }
    var sort by remember(model.router.libraryVisit) { mutableIntStateOf(0) }
    var facet by remember(model.router.libraryVisit) { mutableStateOf("") }
    var deleting by remember { mutableStateOf<LibraryItem?>(null) }
    var details by remember { mutableStateOf<LibraryItem?>(null) }
    /** Stops anything that could write over the new state first. A null mark resets the progress. */
    fun change(item: LibraryItem, mark: Position?) {
        model.scope.launch {
            try {
                if (model.playback.current?.id == item.id) model.playback.stop(save = false)
                if (model.playback.reading?.id == item.id) model.playback.reading = null
                model.playback.pendingSave?.join()
                if (mark == null) model.progress.reset(item.id) else model.progress.save(item.id, item.kind, mark)
                model.refreshPositions()
                if (mark != null) model.tracking.sync(item, mark, model)
                if (!model.offline) model.progress.flush()
            } catch (e: kotlinx.coroutines.CancellationException) { throw e } catch (e: Exception) { model.report(e) }
        }
    }
    fun position(item: LibraryItem) = model.positions[item.id]?.takeIf { it.reset != true }
    fun groups(item: LibraryItem): List<String> {
        val raw = when (sort) {
            2 -> item.author
            3 -> item.facets["series"].orEmpty()
            4 -> item.facets["genres"].orEmpty()
            else -> ""
        }
        return raw.split(",").map { it.trim() }.filter { it.isNotEmpty() }
    }
    val matches = model.library.filter { item ->
        (kind == null || item.kind == kind) && (!(downloaded || model.offline) || model.local(item.id) != null) &&
            (query.isBlank() || "${item.title} ${item.author} ${item.folder}".contains(query.trim(), true))
    }
    val facets = matches.flatMap(::groups).distinct().sortedBy { it.lowercase() }
    val items = matches.filter { facet !in facets || facet in groups(it) }.let { list ->
        if (sort == 0) list.sortedByDescending { position(it)?.at ?: 0 }
        else list.sortedWith(compareBy<LibraryItem> { groups(it).firstOrNull()?.lowercase().orEmpty() }.thenBy { it.title.lowercase() })
    }
    val connected = listOf(TrackerService.anilist to "AniList", TrackerService.hardcover to "Hardcover")
        .filter { !model.tracking.overview?.accounts?.get(it.first.rawValue).isNullOrEmpty() }
    var tracker by remember(model.router.libraryVisit) { mutableStateOf<TrackerService?>(null) }
    if (tracker != null && connected.none { it.first == tracker }) tracker = null
    val filterChips: @Composable () -> Unit = {
        val names = listOf("All", "Downloaded", "Audiobooks", "Books", "Comics", "Manga") + connected.map { it.second }
        val selected = tracker?.let { t -> 6 + connected.indexOfFirst { it.first == t } }
            ?: if (downloaded) 1 else kinds.indexOf(kind).let { if (it == 0) 0 else it + 1 }
        Chips(names, selected, { i ->
            downloaded = i == 1
            tracker = if (i >= 6) connected[i - 6].first else null
            if (i < 6) {
                kind = if (i < 2) null else kinds[i - 1]
                kind?.let { model.category = it }
            }
        })
    }
    val gridState = androidx.compose.foundation.lazy.grid.rememberLazyGridState()
    LaunchedEffect(model.router.libraryVisit, kind, downloaded) { gridState.scrollToItem(0) }
    LivingCanvas {
        val service = tracker
        if (service != null) TrackerList(model, service, query, insets) {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                SearchField(query, { query = it }, "Find a title or author")
                filterChips()
            }
        }
        else PullToRefreshBox(model.loadingLibrary, { model.scope.launch { model.refreshLibrary() } }, Modifier.fillMaxSize()) {
        LazyVerticalGrid(GridCells.Adaptive(when (model.theme.prefs.covers) {
            "small" -> 110.dp
            "large" -> 170.dp
            else -> 145.dp
        }), Modifier.fillMaxSize(), gridState, contentPadding = merge(insets, 16),
            horizontalArrangement = Arrangement.spacedBy(16.dp), verticalArrangement = Arrangement.spacedBy(22.dp)) {
            item(span = { GridItemSpan(maxLineSpan) }) {
                Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    SearchField(query, { query = it }, "Find a title or author")
                    filterChips()
                    val sorts = listOf("Recently opened", "Title A–Z", "Author", "Series", "Genre")
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Secondary("${items.size} ${if (items.size == 1) "title" else "titles"}", Modifier.weight(1f))
                        DropDown(sorts[sort], sorts, sort) { sort = it; facet = "" }
                    }
                    if (facets.isNotEmpty()) DropDown(facet.ifEmpty { "All groups" }, listOf("All groups") + facets,
                            facets.indexOf(facet) + 1) { facet = if (it == 0) "" else facets[it - 1] }
                    if (model.offline) Secondary("Offline. Showing downloaded titles.")
                    model.libraryError?.let { Secondary(it) }
                    val resume = items.firstOrNull { (position(it)?.done ?: 1.0) < .95 }
                    if (query.isBlank() && sort == 0 && resume != null) GlassSurface(Modifier.fillMaxWidth(), RoundedCornerShape(22.dp)) {
                        val source = "resume/${resume.id}"
                        Row(Modifier.fillMaxWidth().clickable { model.open(resume, source) }.padding(12.dp),
                            horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
                            model.Cover(resume.cover, resume.title, resume.author, resume.kind, Modifier.width(68.dp), source)
                            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                Text(if (resume.kind == BookKind.audio) "Continue listening" else "Continue reading",
                                    style = Theme.caption, color = LocalAccent.current)
                                Text(resume.title, style = Theme.bookCaption, maxLines = 2)
                                Secondary((if (resume.files.size > 1) "Part ${(position(resume)?.file ?: 0) + 1} · " else "") +
                                    "${((position(resume)?.done ?: 0.0) * 100).toInt()} %")
                            }
                        }
                    }
                }
            }
            if (kind == null && !downloaded && query.isBlank() && !model.saved.state?.wishlist.isNullOrEmpty()) {
                item("wishlist", span = { GridItemSpan(maxLineSpan) }) { WishlistShelf(model, horizontal = 0) }
            }
            if (items.isEmpty()) item(span = { GridItemSpan(maxLineSpan) }) {
                if (model.loadingLibrary) ShelfLoading()
                else EmptyView("No titles here", Icons.Default.MenuBook) {
                    if (query.isNotBlank()) GlassButton({ query = "" }) { Text("Clear search") }
                    else GlassButton({ model.router.select(AppTab.discovery) }) { Text("Open Discovery") }
                }
            }
            items(items, key = { it.id }) { item ->
                val source = "library/${item.id}"
                val mark = position(item)
                val actions = listOf(
                    BookAction(if (item.kind == BookKind.audio) "Play" else "Open",
                        if (item.kind == BookKind.audio) Icons.Default.PlayArrow else Icons.Default.MenuBook) { model.open(item, source) },
                    BookAction("View details", Icons.Default.Info) { details = item },
                ) + model.downloadActions(item) + listOfNotNull(
                    BookAction("Edit metadata", Icons.Default.Edit, enabled = !model.offline) {
                        model.router.push(Route.editor(item.id))
                    },
                    BookAction("Mark as finished", Icons.Default.Check) {
                        change(item, Position(done = 1.0, file = maxOf(0, item.files.size - 1), fileDone = true, value = 0.0))
                    }.takeIf { (mark?.done ?: 0.0) < .95 },
                    BookAction("Reset progress", Icons.Default.Replay) { change(item, null) }.takeIf { mark != null },
                    BookAction("Delete from library", Icons.Default.Delete, destructive = true,
                        enabled = !model.offline) { deleting = item })
                GlassContextMenu(actions, Modifier.rise(lazyCell = true), onClick = { model.open(item, source) }) {
                    Column(verticalArrangement = Arrangement.spacedBy(5.dp)) {
                        Box {
                            model.Cover(item.cover, item.title, item.author, item.kind, Modifier.fillMaxWidth(), source)
                            var menu by remember { mutableStateOf(false) }
                            Box(Modifier.align(Alignment.TopEnd).padding(6.dp)) {
                                GlassMenu(menu, { menu = false }, actions) {
                                    Box(Modifier.size(48.dp).clip(CircleShape).background(Color.Black.copy(alpha = .55f))
                                        .clickable { menu = true }, contentAlignment = Alignment.Center) {
                                        Icon(Icons.Default.MoreHoriz, "Actions for ${item.title}", Modifier.size(20.dp), tint = Color.White)
                                    }
                                }
                            }
                            if (model.local(item.id) != null) Icon(Icons.Default.ArrowCircleDown, "Downloaded",
                                Modifier.align(Alignment.BottomEnd).padding(6.dp).background(Color.Black.copy(alpha = .7f), CircleShape),
                                tint = Color.White)
                        }
                        model.fractions[item.id]?.let { LinearProgressIndicator({ it.toFloat() }, Modifier.fillMaxWidth()) }
                        model.downloadErrors[item.id]?.let { Secondary(it) }
                        Text(item.title, style = Theme.bookCaption, fontSize = 17.sp, lineHeight = 22.sp, color = Color.White, maxLines = 4)
                        Secondary(groups(item).firstOrNull() ?: item.author.ifEmpty { "Unknown author" }, lines = 2)
                        val detail = mark?.let { p ->
                            when {
                                p.done >= .95 -> "✓ Finished"
                                item.kind == BookKind.audio -> clock(p.value ?: 0.0)
                                p.value != null -> "Page ${p.value!!.toInt() + 1}"
                                else -> "${(p.done * 100).toInt()}%"
                            }
                        }
                        Text(listOfNotNull(item.kind.singular(), detail).joinToString(" · "), style = Theme.caption,
                            color = LocalAccent.current)
                    }
                }
            }
        }
        }
    }
    details?.let { BookDetails(model, it) { details = null } }
    deleting?.let { item ->
        ConfirmationDialog("Delete “${item.title}”?", "Its files are removed from the server and from Audiobookshelf. This cannot be undone.",
            listOf(BookAction("Delete", destructive = true) {
                deleting = null
                model.scope.launch {
                    try {
                        model.client.deleteLibraryItem(item.id)
                        model.refreshLibrary()
                    } catch (e: Exception) { model.report(e) }
                }
            }), { deleting = null })
    }
}

/** A menu-style picker: the current value and a pair of chevrons. */
@Composable
private fun DropDown(value: String, options: List<String>, selected: Int, select: (Int) -> Unit) {
    var open by remember { mutableStateOf(false) }
    GlassMenu(open, { open = false }, options.mapIndexed { i, name -> BookAction(name, checked = i == selected) { select(i) } }) {
        Row(Modifier.clip(CircleShape).clickable { open = true }.padding(horizontal = 4.dp, vertical = 4.dp),
            verticalAlignment = Alignment.CenterVertically) {
            Text(value, color = LocalAccent.current)
            Icon(Icons.Default.UnfoldMore, null, Modifier.size(16.dp), tint = LocalAccent.current)
        }
    }
}
