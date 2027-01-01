package me.febsho.aiobooks.feature.library

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.scale
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.background
import androidx.compose.material3.Icon
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.foundation.lazy.grid.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.launch
import me.febsho.aiobooks.core.*
import me.febsho.aiobooks.design.*
import me.febsho.aiobooks.kit.*
import me.febsho.aiobooks.feature.catalog.WishlistShelf
import me.febsho.aiobooks.feature.reader.BookmarkSheet
import me.febsho.aiobooks.shell.*

private val kinds = listOf<BookKind?>(null, BookKind.audio, BookKind.ebook, BookKind.comic, BookKind.manga)

@Composable
fun LibraryView(model: AppModel, insets: PaddingValues) {
    var kindCode by rememberSaveable { mutableStateOf(model.router.libraryKind?.rawValue.orEmpty()) }
    val kind = kindCode.takeIf(String::isNotBlank)?.let(::BookKind)
    var query by rememberSaveable { mutableStateOf("") }
    var downloaded by rememberSaveable { mutableStateOf(false) }
    val configuration = model.preferences.value<LibraryLayout>("library") ?: LibraryLayout()
    val view = configuration.view.takeIf { it in listOf("grid", "list", "shelves") } ?: "grid"
    val sort = configuration.sort
    val group = configuration.group.ifBlank { if (view == "shelves") "series" else "" }
    fun configure(next: LibraryLayout) = model.preferences.put("library", next)
    var facet by rememberSaveable { mutableStateOf("") }
    var deleting by remember { mutableStateOf<LibraryItem?>(null) }
    var versions by remember { mutableStateOf<LibraryItem?>(null) }
    var collection by remember { mutableStateOf<LibraryItem?>(null) }
    var covers by remember { mutableStateOf<LibraryItem?>(null) }
    var bookmark by remember { mutableStateOf<LibraryItem?>(null) }
    var rating by remember { mutableStateOf<LibraryItem?>(null) }
    var foldering by remember { mutableStateOf<LibraryItem?>(null) }
    var renaming by remember { mutableStateOf<MangaSeries?>(null) }
    var arranging by remember { mutableStateOf(false) }
    val parts = model.preferences.value<LibraryParts>("libraryParts") ?: LibraryParts()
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
    val available = model.library.filter { item ->
        (kind == null || item.kind == kind) && (!(downloaded || model.offline) || model.local(item.id) != null)
    }
    val terms = remember(query) { searchText(query).split(Regex("\\s+")).filter(String::isNotEmpty) }
    fun matchesQuery(value: String): Boolean {
        val normalized = searchText(value)
        return terms.all { normalized.contains(it) }
    }
    val availableById = available.associateBy { it.id }
    val chapterIDs = model.mangaFolders.flatMapTo(hashSetOf()) { it.chapters }
    val series = model.mangaFolders.mapNotNull { folder ->
        val chapters = folder.chapters.mapNotNull(availableById::get)
        if (chapters.isEmpty() || terms.isNotEmpty() &&
            chapters.none {
                matchesQuery("${folder.title} ${folder.author} ${it.title} ${it.author} ${it.folder}")
            }) null else folder.id to chapters
    }.toMap()
    val seriesTiles = model.mangaFolders.filter { it.id in series }.map { folder ->
        val chapters = series.getValue(folder.id)
        LibraryItem(id = folder.id, title = folder.title, author = folder.author, kind = chapters.first().kind,
            cover = folder.cover, added = chapters.maxOf { it.added },
            facets = chapters.first().facets + ("series" to folder.title))
    }
    val standalone = available.filterNot { it.id in chapterIDs }
    val matchingWorks = if (terms.isEmpty()) emptySet() else standalone.filter {
        matchesQuery("${it.title} ${it.author} ${it.folder}")
    }.mapTo(mutableSetOf(), model.works::key)
    val matches = model.works.collapse(standalone).filter {
        terms.isEmpty() || model.works.key(it) in matchingWorks
    } + seriesTiles
    val seriesPositions = series.mapNotNull { (id, chapters) ->
        chapters.mapNotNull(::position).maxByOrNull { it.at }?.let { id to it }
    }.toMap()
    val facets = matches.map { libraryGroup(it, group) }.filter { it.isNotBlank() }.distinct().sortedBy { it.lowercase() }
    val items = sortLibrary(matches.filter { facet !in facets || facet == libraryGroup(it, group) }, sort, model.positions + seriesPositions)
    fun actions(item: LibraryItem, source: String): List<BookAction> = listOf(
        BookAction(if (item.kind == BookKind.audio) "Play" else "Open",
            if (item.kind == BookKind.audio) Icons.Default.PlayArrow else Icons.Default.MenuBook) { model.requestPlay(item, source) },
        BookAction("Details", Icons.Default.Info) { model.router.push(Route.libraryDetail(item.id, item)) },
        BookAction("Versions", Icons.Default.Layers) { versions = item },
        BookAction("Collections", Icons.Default.CollectionsBookmark) { collection = item },
        BookAction("Bookmarks", Icons.Default.Bookmark) { bookmark = item },
        model.finishAction(item),
        BookAction("Rate", Icons.Default.Star) { rating = item },
        BookAction("Move to folder", Icons.Default.Folder) { foldering = item },
    ) + model.downloadActions(item) + listOfNotNull(
        BookAction("Choose cover", Icons.Default.Image, enabled = !model.offline) { covers = item },
        BookAction("Edit metadata", Icons.Default.Edit, enabled = !model.offline) { model.router.push(Route.editor(item.id)) },
        BookAction("Reset progress", Icons.Default.Replay) { change(item, null) }.takeIf { position(item) != null },
        BookAction(if (model.works.versions(item).size > 1) "Delete this version" else "Delete from library",
            Icons.Default.Delete, destructive = true, enabled = !model.offline) { deleting = item })
    val connected = listOf(TrackerService.anilist to "AniList", TrackerService.hardcover to "Hardcover")
        .filter { !model.tracking.overview?.accounts?.get(it.first.rawValue).isNullOrEmpty() }
    var trackerName by rememberSaveable { mutableStateOf("") }
    val tracker = connected.firstOrNull { it.first.rawValue == trackerName }?.first
    val filterChips: @Composable () -> Unit = {
        val names = listOf("All", "Downloaded", "Audiobooks", "Books", "Comics", "Manga") + connected.map { it.second }
        val selected = tracker?.let { t -> 6 + connected.indexOfFirst { it.first == t } }
            ?: if (downloaded) 1 else kinds.indexOf(kind).let { if (it == 0) 0 else it + 1 }
        Chips(names, selected, { i ->
            downloaded = i == 1
            trackerName = if (i >= 6) connected[i - 6].first.rawValue else ""
            if (i < 6) {
                val next = if (i < 2) null else kinds[i - 1]
                kindCode = next?.rawValue.orEmpty()
                next?.let { model.category = it }
            }
        })
    }
    val gridState = androidx.compose.foundation.lazy.grid.rememberLazyGridState()
    var previousFilter by rememberSaveable { mutableStateOf("$kindCode/$downloaded") }
    LaunchedEffect(kindCode, downloaded) {
        if (previousFilter != "$kindCode/$downloaded") gridState.scrollToItem(0)
        previousFilter = "$kindCode/$downloaded"
    }
    val window = LocalBookWindow.current
    val folders = model.mangaFolders.associateBy { it.id }
    val resume = items.asSequence().flatMap { item ->
        series[item.id]?.sortedByDescending { position(it)?.at ?: 0 }?.asSequence() ?: sequenceOf(item)
    }.firstOrNull { (position(it)?.done ?: 1.0) < .95 }
    val showResume = query.isBlank() && sort == "recent" && resume != null
    @Composable fun continueCard(item: LibraryItem, modifier: Modifier) {
        GlassSurface(modifier, RoundedCornerShape(22.dp)) {
            val source = "resume/${item.id}"
            Row(Modifier.fillMaxWidth().clickable { model.requestPlay(item, source) }.padding(12.dp),
                horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
                model.Cover(item.cover, item.title, item.author, item.kind, Modifier.width(68.dp), source,
                    chapter = item.takeIf { it.chapter != null }, fallback = folders[item.chapter?.id]?.cover.orEmpty())
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    Text(if (item.kind == BookKind.audio) "Continue listening" else "Continue reading",
                        style = Theme.caption, color = LocalAccent.current)
                    Text(item.title, style = Theme.bookCaption, maxLines = 2, overflow = TextOverflow.Ellipsis)
                    Secondary((if (item.files.size > 1) "Part ${(position(item)?.file ?: 0) + 1} · " else "") +
                        "${((position(item)?.done ?: 0.0) * 100).toInt()} %")
                }
            }
        }
    }
    @Composable fun tile(item: LibraryItem, source: String, modifier: Modifier = Modifier, list: Boolean = false) {
        val folder = folders[item.id]
        if (folder == null) LibraryCard(model, item, source, actions(item, source), position(item), modifier, list)
        else SeriesFolderTile(model, folder, series[item.id].orEmpty(), source, modifier, list) { renaming = folder }
    }
    LivingCanvas {
        val service = tracker
        if (service != null) TrackerList(model, service, query, insets,
            Modifier.align(Alignment.TopCenter).adaptiveWidth(FormWidth)) {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                SearchField(query, { query = it }, "Find a title or author")
                filterChips()
            }
        }
        else PullToRefreshBox(model.loadingLibrary, { model.scope.launch { model.refreshLibrary() } },
            Modifier.align(Alignment.TopCenter).adaptiveWidth(GalleryWidth).fillMaxSize()) {
        LazyVerticalGrid(if (view == "list") GridCells.Adaptive(300.dp)
            else if (view != "grid") GridCells.Fixed(1) else GridCells.Adaptive(when (model.theme.prefs.covers) {
            "small" -> 110.dp
            "large" -> 170.dp
            else -> 145.dp
        }), Modifier.fillMaxSize(), gridState, contentPadding = merge(insets, 16),
            horizontalArrangement = Arrangement.spacedBy(16.dp), verticalArrangement = Arrangement.spacedBy(22.dp)) {
            item(span = { GridItemSpan(maxLineSpan) }) {
                Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    if (showResume && resume != null && window.wide && parts.shows("resume")) {
                        Row(horizontalArrangement = Arrangement.spacedBy(16.dp), verticalAlignment = Alignment.CenterVertically) {
                            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                                SearchField(query, { query = it }, "Find a title or author")
                                filterChips()
                            }
                            continueCard(resume, Modifier.weight(.85f))
                        }
                    } else {
                        SearchField(query, { query = it }, "Find a title or author")
                        filterChips()
                    }
                    val views = listOf("grid", "list", "shelves")
                    val sorts = listOf("recent" to "Recently opened", "added" to "Recently added", "title" to "Title",
                        "author" to "Author", "progress" to "Progress")
                    val groups = listOf("" to "No grouping", "author" to "Author", "series" to "Series", "genres" to "Genres")
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        Secondary("${items.size} titles", Modifier.weight(1f))
                        ViewSwitch(views.indexOf(view)) { configure(configuration.copy(view = views[it])) }
                        GlassMenuButton(Icons.Default.SwapVert, "Sort and group",
                            sorts.map { (key, name) -> BookAction(name, checked = key == sort) { configure(configuration.copy(sort = key)) } } +
                                groups.map { (key, name) ->
                                    BookAction(if (key.isEmpty()) name else "Group by ${name.lowercase()}", checked = key == group) {
                                        configure(configuration.copy(group = key)); facet = ""
                                    }
                                } + BookAction("Arrange sections", Icons.Default.Dashboard) { arranging = true })
                    }
                    if (facets.isNotEmpty()) DropDown(facet.ifEmpty { "All groups" }, listOf("All groups") + facets,
                        facets.indexOf(facet) + 1) { facet = if (it == 0) "" else facets[it - 1] }
                    if (model.offline) Secondary("Offline. Showing downloaded titles.")
                    model.libraryError?.let { Secondary(it) }
                }
            }
            val everything = kind == null && !downloaded && query.isBlank()
            parts.ordered.takeWhile { it != "titles" }.forEach { part -> libraryPart(model, part, parts, everything,
                resume.takeIf { showResume && !window.wide }) { continueCard(it, Modifier.fillMaxWidth()) } }
            if (items.isEmpty()) item(span = { GridItemSpan(maxLineSpan) }) {
                if (model.loadingLibrary) ShelfLoading()
                else EmptyView("No titles here", Icons.Default.MenuBook) {
                    if (query.isNotBlank()) GlassButton({ query = "" }) { Text("Clear search") }
                    else GlassButton({ model.router.select(AppTab.discovery) }) { Text("Open Discovery") }
                }
            }
            val shelves = items.groupBy { libraryGroup(it, group).ifBlank { "Other titles" } }
            if (view == "shelves") {
                shelves.forEach { (name, books) ->
                    item("shelf/$name") {
                        Column(verticalArrangement = Arrangement.spacedBy(9.dp)) {
                            ShelfHeading(name, { model.router.push(Route.Page(name) { padding ->
                                ShelfGrid(model, books.map(::libraryRow), padding, "library/$name", libraryBacked = true, downloadedOnly = downloaded, series = folders)
                            }) })
                            LazyRow(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                                items(books, key = { it.id }) { item ->
                                    val source = "library/shelf/${item.id}"
                                    tile(item, source, Modifier.width(window.coverSize(122.dp)))
                                }
                            }
                        }
                    }
                }
            } else {
                val sections = if (group.isEmpty()) mapOf("" to items) else shelves
                sections.forEach { (name, books) ->
                    if (name.isNotBlank()) item("group/$name", span = { GridItemSpan(maxLineSpan) }) {
                        ShelfHeading(name, { model.router.push(Route.Page(name) { padding ->
                            ShelfGrid(model, books.map(::libraryRow), padding, "library/$name", libraryBacked = true, downloadedOnly = downloaded, series = folders)
                        }) })
                    }
                    items(books, key = { it.id }) { item ->
                        val source = "library/${item.id}"
                        tile(item, source, list = view == "list")
                    }
                }
            }
            parts.ordered.dropWhile { it != "titles" }.drop(1).forEach { part -> libraryPart(model, part, parts, everything,
                resume.takeIf { showResume && !window.wide }) { continueCard(it, Modifier.fillMaxWidth()) } }
        }
        }
    }
    rating?.let { RatingSheet(model, it) { rating = null } }
    foldering?.let { FolderSheet(model, it) { foldering = null } }
    renaming?.let { RenameFolderDialog(model, it) { renaming = null } }
    if (arranging) LibraryPartsSheet(model, parts) { arranging = false }
    covers?.let { CoverChoices(model, it.id, it.title, it.author, it.kind, it.cover) { covers = null } }
    versions?.let { VersionsSheet(model, it) { versions = null } }
    collection?.let { CollectionPicker(model, it) { collection = null } }
    bookmark?.let { item ->
        val mark = position(item)
        BookmarkSheet(model, item, Bookmark(item = item.id, file = mark?.file ?: 0,
            page = mark?.value?.toInt() ?: 0, count = mark?.count ?: 0, label = "Last position"), {
            model.openBookmark(item, it)
        }, allowAdd = false) { bookmark = null }
    }
    deleting?.let { item ->
        ConfirmationDialog("Delete “${item.title}”?", "Its files are removed from the server and from Audiobookshelf. This cannot be undone.",
            listOf(BookAction("Delete", destructive = true) {
                deleting = null
                model.scope.launch {
                    try {
                        model.client.deleteLibraryItem(item.id)
                        model.replaceInCollections(item)
                        model.refreshLibrary()
                    } catch (e: Exception) { model.report(e) }
                }
            }), { deleting = null })
    }
}

@Composable
internal fun SeriesFolderTile(model: AppModel, folder: MangaSeries, chapters: List<LibraryItem>, source: String,
                              modifier: Modifier = Modifier, list: Boolean = false, rename: () -> Unit = {}) {
    val open = { model.router.push(Route.mangaSeries(folder)) }
    val first = orderedChapters(chapters).firstOrNull()
    val word = if (folder.titles) "title" else "chapter"
    val count = "${chapters.size} $word${if (chapters.size == 1) "" else "s"}"
    @Composable fun artwork(frame: Modifier) {
        model.Cover(folder.cover, folder.title, folder.author, chapters.firstOrNull()?.kind ?: BookKind.manga, frame, source,
            ratio = .70f, pixelLimit = 520, fallback = first?.cover.orEmpty(), chapter = first)
    }
    @Composable fun label() {
        Text(folder.title, style = Theme.bookCaption, maxLines = 2, overflow = TextOverflow.Ellipsis)
        Secondary(folder.author, lines = 1)
        Text(count, style = Theme.caption, color = LocalAccent.current)
    }
    GlassContextMenu(model.seriesActions(folder, chapters, rename), modifier, onClick = open) {
        if (list) Row(Modifier.fillMaxWidth().padding(vertical = 3.dp),
            horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
            artwork(Modifier.width(58.dp))
            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) { label() }
        } else Column(verticalArrangement = Arrangement.spacedBy(5.dp)) {
            artwork(Modifier.fillMaxWidth())
            label()
        }
    }
}

@Composable
private fun LibraryCard(model: AppModel, item: LibraryItem, source: String, actions: List<BookAction>,
                        mark: Position?, modifier: Modifier = Modifier, list: Boolean = false) {
    @Composable fun cover(frame: Modifier) {
        Box(frame.aspectRatio(.70f)) {
            model.Cover(item.cover, item.title, item.author, item.kind,
                Modifier.matchParentSize(), source, ratio = .70f, pixelLimit = 520)
            if (mark != null) LinearProgressIndicator({ mark.done.toFloat().coerceIn(0f, 1f) },
                Modifier.align(Alignment.BottomCenter).fillMaxWidth().padding(horizontal = 6.dp, vertical = 5.dp).height(4.dp),
                color = LocalAccent.current, trackColor = Color.Black.copy(alpha = .7f))
            val count = model.works.versions(item).size
            if (count > 1 && !list) VersionBadge("$count versions", Modifier.align(Alignment.BottomStart).padding(start = 5.dp, bottom = 13.dp, end = 5.dp))
            if (model.local(item.id) != null) Icon(Icons.Default.ArrowCircleDown, "Downloaded",
                Modifier.align(Alignment.BottomEnd).padding(6.dp).background(Color.Black.copy(alpha = .7f), CircleShape), tint = Color.White)
        }
    }
    @Composable fun copy(frame: Modifier) {
        Column(frame, verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(item.title, style = Theme.bookCaption, color = Color.White, minLines = 2, maxLines = 2, overflow = TextOverflow.Ellipsis)
            Secondary(item.author.ifBlank { "Unknown author" }, lines = 1)
            val finished = model.saved.isSetAside(item)
            Text(listOfNotNull(item.kind.singular(), when {
                finished -> "Finished"
                mark != null -> "${(mark.done * 100).toInt()}%"
                else -> null
            }).joinToString(" · "), style = Theme.caption, color = LocalAccent.current, maxLines = 1)
            val count = model.works.versions(item).size
            if (list && count > 1) Secondary("$count versions")
            model.fractions[item.id]?.let { LinearProgressIndicator({ it.toFloat() }, Modifier.fillMaxWidth()) }
        }
    }
    GlassContextMenu(actions, modifier, onClick = { model.requestPlay(item, source) }) {
        if (list) Row(Modifier.fillMaxWidth().padding(vertical = 3.dp), verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            cover(Modifier.width(58.dp))
            copy(Modifier.weight(1f))
            GlassMenuButton(Icons.Default.MoreHoriz, "Actions for ${item.title}", actions)
        } else Column(verticalArrangement = Arrangement.spacedBy(5.dp)) {
            Box {
                cover(Modifier.fillMaxWidth())
                GlassMenuButton(Icons.Default.MoreHoriz, "Actions for ${item.title}", actions, Modifier.align(Alignment.TopEnd).scale(.64f))
            }
            copy(Modifier.fillMaxWidth())
        }
    }
}

/** Grid, list or shelves as three symbols. */
@Composable
private fun ViewSwitch(selected: Int, select: (Int) -> Unit) {
    GlassSurface(shape = CircleShape) {
        Row(Modifier.padding(3.dp)) {
            listOf(Icons.Default.GridView to "Grid", Icons.Default.ViewList to "List", Icons.Default.LibraryBooks to "Shelves")
                .forEachIndexed { index, (icon, label) ->
                    Box(Modifier.size(46.dp, 40.dp).clip(CircleShape)
                        .background(if (index == selected) Color.White.copy(alpha = .22f) else Color.Transparent)
                        .clickable { select(index) }, contentAlignment = Alignment.Center) {
                        Icon(icon, label, Modifier.size(20.dp), tint = Color.White.copy(alpha = if (index == selected) 1f else .7f))
                    }
                }
        }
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

/** The parts of the library page; the web client keeps the same key "libraryParts". */
@kotlinx.serialization.Serializable
internal data class LibraryParts(val order: List<String> = emptyList(), val hidden: List<String> = emptyList()) {
    val ordered get() = (order + listOf("wishlist", "collections", "resume", "titles"))
        .filter { it in names }.distinct()
    fun shows(part: String) = part !in hidden

    companion object {
        val names = mapOf("wishlist" to "Wishlist", "collections" to "Collections", "resume" to "Continue reading",
            "titles" to "Your titles")
    }
}

private fun LazyGridScope.libraryPart(model: AppModel, part: String, parts: LibraryParts, everything: Boolean,
                                      resume: LibraryItem?, card: @Composable (LibraryItem) -> Unit) {
    if (!parts.shows(part)) return
    when (part) {
        "resume" -> if (resume != null) item("resume", span = { GridItemSpan(maxLineSpan) }) { card(resume) }
        "collections" -> if (everything) item("collections", span = { GridItemSpan(maxLineSpan) }) { CollectionsShelf(model) }
        "wishlist" -> if (everything && !model.saved.state?.wishlist.isNullOrEmpty())
            item("wishlist", span = { GridItemSpan(maxLineSpan) }) { WishlistShelf(model, horizontal = 0) }
    }
}

@Composable
private fun LibraryPartsSheet(model: AppModel, initial: LibraryParts, close: () -> Unit) {
    var parts by remember { mutableStateOf(initial) }
    BookSheet(close) {
        Row(Modifier.fillMaxWidth().padding(16.dp), verticalAlignment = Alignment.CenterVertically) {
            Heading("Arrange library", Modifier.weight(1f))
            GlassButton({ model.preferences.put("libraryParts", parts.copy(order = parts.ordered)); close() },
                prominent = true) { Text("Done") }
        }
        parts.ordered.forEachIndexed { index, part ->
            fun move(offset: Int) {
                val order = parts.ordered.toMutableList()
                order.removeAt(index)
                order.add(index + offset, part)
                parts = parts.copy(order = order)
            }
            FormRow(LibraryParts.names[part].orEmpty(), chevron = false) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    GlassIconButton(Icons.Default.KeyboardArrowUp, "Move up", { move(-1) }, enabled = index > 0)
                    GlassIconButton(Icons.Default.KeyboardArrowDown, "Move down", { move(1) }, enabled = index < parts.ordered.lastIndex)
                    if (part != "titles") IOSSwitch(parts.shows(part), { shown ->
                        parts = parts.copy(hidden = if (shown) parts.hidden - part else parts.hidden + part)
                    })
                }
            }
        }
    }
}
