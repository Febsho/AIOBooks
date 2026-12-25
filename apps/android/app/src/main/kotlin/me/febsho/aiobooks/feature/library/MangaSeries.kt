package me.febsho.aiobooks.feature.library

import androidx.compose.ui.platform.LocalContext
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import me.febsho.aiobooks.core.*
import me.febsho.aiobooks.design.*
import me.febsho.aiobooks.feature.catalog.ReleaseRow
import me.febsho.aiobooks.feature.catalog.ReviewView
import me.febsho.aiobooks.feature.settings.Field
import me.febsho.aiobooks.kit.*
import me.febsho.aiobooks.shell.*

@Composable
internal fun MangaSeriesView(model: AppModel, folder: MangaSeries, insets: PaddingValues) {
    val scope = rememberCoroutineScope()
    val series = model.mangaFolders.firstOrNull { it.id == folder.id } ?: folder.copy(chapters = emptyList())
    val owned = orderedChapters(model.library.filter { it.id in series.chapters })
    val chapters = owned.filter { !model.offline || model.local(it.id) != null }
    val online = !model.offline && !model.needsSignIn
    var detail by remember(series.id) { mutableStateOf<MangaSeriesResponse?>(null) }
    val gapKey = "series.gaps.${model.accountID}.${series.id}"
    var knownGaps by remember(gapKey) {
        mutableStateOf(model.app.storage.getStringSet(gapKey, emptySet()).orEmpty().toList())
    }
    fun saveGaps(numbers: List<String>) {
        knownGaps = numbers
        model.app.storage.edit().putStringSet(gapKey, numbers.toSet()).apply()
    }
    var error by remember { mutableStateOf<String?>(null) }
    var busy by remember { mutableStateOf(false) }
    var gap by remember { mutableStateOf<String?>(null) }
    var pageCover by remember { mutableStateOf<LibraryItem?>(null) }
    var cover by remember { mutableStateOf(false) }
    var matching by remember { mutableStateOf(false) }
    var deleting by remember { mutableStateOf(false) }
    var renaming by remember { mutableStateOf(false) }
    var rating by remember { mutableStateOf<LibraryItem?>(null) }
    var foldering by remember { mutableStateOf<LibraryItem?>(null) }
    val remotePositions = detail?.series?.chapters.orEmpty().associate { it.id to it.progress }
    fun position(item: LibraryItem): Position? {
        val local = model.positions[item.id]
        val remote = remotePositions[item.id]
        return if (local != null && local.at >= (remote?.at ?: 0)) local else remote
    }
    val resume = continueChapter(chapters, ::position)
    val read = chapters.filter { position(it).chapterRead() }
    val gaps = mangaGaps(owned, knownGaps + detail?.gaps.orEmpty())
    LaunchedEffect(series.id, series.chapters, online) {
        if (online && owned.isNotEmpty() && !series.custom) {
            try {
                detail = model.client.mangaSeries(series.id)
                saveGaps((knownGaps + detail?.gaps.orEmpty()).distinct())
            } catch (e: CancellationException) { throw e }
            catch (e: Exception) { if (!model.expired(e)) error = errorMessage(e) }
        }
    }
    fun runAction(block: suspend () -> Unit) {
        if (busy) return
        busy = true
        error = null
        scope.launch {
            try { block() }
            catch (e: CancellationException) { throw e }
            catch (e: Exception) { if (!model.expired(e)) error = errorMessage(e) }
            finally { busy = false }
        }
    }
    val context = LocalContext.current
    val viewStore = remember { context.getSharedPreferences("series", 0) }
    var largeCovers by remember { mutableStateOf(viewStore.getBoolean("largeCovers", false)) }
    val columns = when {
        largeCovers -> GridCells.Adaptive(150.dp)
        LocalBookWindow.current.wide -> GridCells.Adaptive(300.dp)
        else -> GridCells.Fixed(1)
    }
    LivingCanvas {
        LazyVerticalGrid(columns, Modifier.align(Alignment.TopCenter).adaptiveWidth(DetailWidth).fillMaxSize(),
            contentPadding = merge(insets, 16), horizontalArrangement = Arrangement.spacedBy(14.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp)) {
            item("series", span = { GridItemSpan(maxLineSpan) }) {
                DetailColumns(spacing = 10.dp, cover = { modifier ->
                    // The page takes the colours of the series cover, like the page of a single title.
                    model.Cover(series.cover, series.title, series.author, BookKind.manga, modifier.width(170.dp),
                        illuminate = true, fallback = chapters.firstOrNull()?.cover.orEmpty(), chapter = chapters.firstOrNull())
                }) {
                    Heading(series.title)
                    if (series.author.isNotBlank()) Secondary(series.author)
                    Secondary("${chapters.size} ${if (series.custom) "titles" else "chapters"} · ${read.size} read")
                    if (!online) Secondary("Offline chapters are available on this device.")
                    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        GlassButton({
                            largeCovers = !largeCovers
                            viewStore.edit().putBoolean("largeCovers", largeCovers).apply()
                        }) { Text(if (largeCovers) "Show as list" else "Large covers") }
                        resume?.let { next ->
                            GlassButton({ model.open(next) }, prominent = true) { Text("Continue") }
                        }
                        if (online && series.custom) {
                            GlassButton({ renaming = true }) { Text("Rename folder") }
                            GlassButton({ model.placeInFolder(series.chapters, "") }) { Text("Remove folder") }
                        } else if (online && owned.isNotEmpty()) {
                            GlassButton({ model.showSeriesDetails(series) }) { Text("Series details") }
                            GlassButton({ cover = true }) { Text("Series cover") }
                            GlassButton({ matching = true }) { Text("AniList match") }
                        }
                        if (read.isNotEmpty()) GlassButton({ deleting = true }, enabled = !busy) {
                            Text(if (online) "Delete read chapters" else "Remove read downloads")
                        }
                    }
                    error?.let { Secondary(it) }
                }
            }
            if (chapters.isEmpty()) item(span = { GridItemSpan(maxLineSpan) }) { Secondary("No chapters available.") }
            items(chapters, key = { it.id }) { chapter ->
                val isRead = position(chapter).chapterRead()
                val open = { model.open(chapter) }
                val actions = listOf(
                    BookAction(if (isRead) "Mark unread" else "Mark read") {
                        model.scope.launch {
                            try {
                                if (model.playback.reading?.id == chapter.id) model.playback.reading = null
                                model.playback.pendingSave?.join()
                                if (isRead) model.progress.reset(chapter.id)
                                else model.progress.save(chapter.id, chapter.kind, Position(done = 1.0, fileDone = false))
                                model.refreshPositions()
                                if (online) model.syncPositions(chapter.id, pull = false)
                            } catch (e: CancellationException) { throw e }
                            catch (e: Exception) { model.report(e) }
                        }
                    },
                    BookAction("Pick cover page", Icons.Default.Image, enabled = online || model.local(chapter.id) != null) { pageCover = chapter },
                    BookAction("Details", Icons.Default.Info) { model.router.push(Route.libraryDetail(chapter.id, chapter)) },
                    BookAction("Rate", Icons.Default.Star) { rating = chapter },
                    BookAction("Move to folder", Icons.Default.Folder, enabled = online) { foldering = chapter },
                ) + model.downloadActions(chapter)
                val title = chapter.chapter?.number?.takeIf { !series.custom }?.let { "Chapter $it" } ?: chapter.title
                if (largeCovers) Column(Modifier.fillMaxWidth().clickable(onClick = open), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    model.Cover(chapter.cover, chapter.title, chapter.author, chapter.kind, Modifier.fillMaxWidth(),
                        pixelLimit = 520, fallback = series.cover, chapter = chapter)
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Column(Modifier.weight(1f)) {
                            Text(title, style = Theme.bookCaption, maxLines = 2)
                            Secondary(if (isRead) "Read" else "Unread")
                        }
                        GlassMenuButton(Icons.Default.MoreHoriz, "Chapter actions", actions)
                    }
                } else Row(Modifier.fillMaxWidth().clickable(onClick = open), verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    model.Cover(chapter.cover, chapter.title, chapter.author, chapter.kind, Modifier.width(64.dp),
                        pixelLimit = 280, fallback = series.cover, chapter = chapter)
                    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        Text(title, style = Theme.bookCaption)
                        chapter.chapter?.label?.takeIf { it.isNotBlank() && it != title }?.let { Secondary(it) }
                        Secondary(if (isRead) "Read" else "Unread")
                        if (model.local(chapter.id) != null) Secondary("Downloaded")
                    }
                    GlassMenuButton(Icons.Default.MoreHoriz, "Chapter actions", actions)
                }
            }
            if (owned.isNotEmpty() && !series.custom) item("missing", span = { GridItemSpan(maxLineSpan) }) {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Heading("Missing chapters")
                    if (gaps.isEmpty()) Secondary("No gaps found.")
                    else SearchPicker("Get a missing chapter · ${gaps.size}", gaps, label = { "Chapter $it" },
                        enabled = online) { gap = it }
                    if (online) GlassButton({
                        runAction { saveGaps(model.client.seriesGaps(series.id).gaps) }
                    }, enabled = !busy) { Text("Check catalog for gaps") }
                    else if (gaps.isNotEmpty()) Secondary("Connect to download missing chapters.")
                }
            }
        }
    }
    if (renaming) RenameFolderDialog(model, series) { renaming = false }
    rating?.let { RatingSheet(model, it) { rating = null } }
    foldering?.let { FolderSheet(model, it) { foldering = null } }
    if (deleting) ConfirmationDialog(
        if (online) "Delete read chapters?" else "Remove read downloads?",
        if (online) "Read chapters will be deleted from your library and this device." else "This frees space on this device.",
        listOf(BookAction(if (online) "Delete" else "Remove", destructive = true) {
            deleting = false
            runAction {
                if (online) {
                    model.playback.pendingSave?.join()
                    model.syncPositions(pull = false)
                    val result = model.client.deleteReadChapters(series.id)
                    owned.filter { it.id in result.deleted }.forEach(model::replaceInCollections)
                    model.refreshLibrary()
                    if (result.failed.isNotEmpty()) error = result.failed.values.joinToString("\n")
                } else read.forEach { model.removeDownload(it.id) }
            }
        }), { deleting = false })
    gap?.let { number -> GapDownloads(model, series.id, number) { gap = null } }
    pageCover?.let { item -> ChapterCoverPicker(model, item) { pageCover = null } }
    if (cover) CoverChoices(model, series.id, series.title, series.author, BookKind.manga, series.cover,
        series = true, affected = owned.map { it.cover }) { cover = false }
    if (matching) SeriesMatchPicker(model, series) { matching = false }
}

@Composable
private fun GapDownloads(model: AppModel, series: String, number: String, close: () -> Unit) {
    var book by remember { mutableStateOf<Book?>(null) }
    var releases by remember { mutableStateOf<List<Release>?>(null) }
    var review by remember { mutableStateOf<Release?>(null) }
    var message by remember { mutableStateOf<String?>(null) }
    val language = model.theme.language
    LaunchedEffect(series, number, language) {
        try {
            val found = model.client.findChapter(series, number)
            book = found.book
            val result = model.client.chapters(found.book.id, language, offset = 0, selection = found.number)
            releases = result.rows.filterIsInstance<ChapterRow.Chapter>().map { it.item }
                .filter { it.id.isNotBlank() }.distinctBy { it.id }
            if (releases.isNullOrEmpty()) {
                message = result.warnings.takeIf { it.isNotEmpty() }?.joinToString("\n")
                    ?: "No download sources returned this chapter."
            }
        } catch (e: CancellationException) { throw e }
        catch (e: Exception) { if (!model.expired(e)) message = errorMessage(e) }
    }
    val selected = review
    val current = book
    if (selected != null && current != null) {
        ReviewView(model, current, ReleaseRow(selected, null, true), selected.lang.orEmpty().ifBlank { language }) { review = null }
    } else BookSheet(close) {
        LazyColumn(contentPadding = PaddingValues(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            item {
                Heading("Download chapter $number")
                message?.let { Secondary(it) }
                if (releases == null && message == null) LoadingView()
            }
            items(releases.orEmpty(), key = { it.id }) { release ->
                FormRow(release.display?.name ?: release.title, subtitle = release.display?.description
                    ?: listOfNotNull(release.source, release.group).filter { it.isNotBlank() }.joinToString(" · "),
                    onClick = { review = release })
            }
        }
    }
}

@Composable
private fun SeriesMatchPicker(model: AppModel, series: MangaSeries, close: () -> Unit) {
    val scope = rememberCoroutineScope()
    var query by remember { mutableStateOf(series.title) }
    var match by remember { mutableStateOf<SeriesTrackerMatch?>(null) }
    var results by remember { mutableStateOf<List<TrackerMatch>>(emptyList()) }
    var message by remember { mutableStateOf<String?>(null) }
    var busy by remember { mutableStateOf(false) }
    fun runAction(block: suspend () -> Unit) {
        if (busy) return
        busy = true
        message = null
        scope.launch {
            try { block() }
            catch (e: CancellationException) { throw e }
            catch (e: Exception) { if (!model.expired(e)) message = errorMessage(e) }
            finally { busy = false }
        }
    }
    LaunchedEffect(series.id) { runAction { match = model.client.seriesMatch(series.id) } }
    BookSheet(close) {
        LazyColumn(contentPadding = PaddingValues(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            item {
                Heading("AniList match")
                val state = match
                if (state?.connected == true) {
                    Secondary(state.match?.title?.let { "Current match · $it" } ?: "No match selected.")
                    Field("Search AniList manga", query) { query = it }
                    GlassButton({
                        runAction {
                            results = model.client.trackerSearch(TrackerService.anilist, query.trim(), series.id).found
                            if (results.isEmpty()) message = "No matches found."
                        }
                    }, enabled = !busy && query.isNotBlank()) { Text("Search") }
                } else if (state != null) Secondary("Connect AniList in Tracking settings to choose a match.")
                if (busy) LoadingView()
                message?.let { Secondary(it) }
            }
            items(results, key = { it.id }) { candidate ->
                FormRow(candidate.title, subtitle = candidate.detail, onClick = {
                    runAction {
                        model.client.linkTracker(TrackerService.anilist, series.id, candidate.id, candidate.title)
                        close()
                    }
                })
            }
        }
    }
}
