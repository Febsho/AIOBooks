package me.febsho.aiobooks.shell

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.grid.*
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.LibraryBooks
import androidx.compose.material.icons.filled.SwapVert
import androidx.compose.material3.Icon
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import me.febsho.aiobooks.core.*
import me.febsho.aiobooks.design.*
import me.febsho.aiobooks.feature.library.VersionsSheet
import me.febsho.aiobooks.kit.*

private val shelfKinds = listOf(BookKind.audio, BookKind.ebook, BookKind.comic, BookKind.manga)
internal fun BookKind.filterLabel() = if (this == BookKind.ebook) "E-books" else label()

internal data class ShelfBook(
    val id: String,
    val title: String,
    val author: String,
    val cover: String,
    val kind: BookKind,
    val item: LibraryItem? = null,
    val catalog: Book? = null,
    val label: String? = null,
    val current: Boolean = false,
    val year: String = "",
    val details: Boolean = false,
    val ownedHint: Boolean = false,
)

internal fun AppModel.catalogRow(book: Book, label: String? = null) =
    ShelfBook(book.id, catalogTitle(book), book.author, book.cover, book.kind, catalog = book,
        label = label, year = book.releaseDate.ifBlank { book.year?.toString()?.trim('"').orEmpty() })

internal fun libraryRow(item: LibraryItem) =
    ShelfBook(item.id, item.title, item.author, item.cover, item.kind, item = item)

@Composable
internal fun ShelfHeading(title: String, onOpen: () -> Unit, modifier: Modifier = Modifier) {
    Row(modifier.fillMaxWidth().heightIn(min = 44.dp).clickable(role = Role.Button, onClick = onOpen)
        .semantics { heading() }, verticalAlignment = Alignment.CenterVertically) {
        Heading(title, Modifier.weight(1f, fill = false))
        Spacer(Modifier.width(6.dp))
        Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, null, Modifier.size(20.dp))
    }
}

@Composable
internal fun AppModel.ShelfTile(row: ShelfBook, source: String, modifier: Modifier = Modifier,
                                beforeOpen: () -> Unit = {}, actions: List<BookAction> = emptyList()) {
    val item = row.item
    val owned = item ?: row.catalog?.let(::owned)
    val versionCount = owned?.let { works.versions(it).size } ?: 0
    var versions by remember { mutableStateOf(false) }
    val versionLabel = "$versionCount versions".takeIf { versionCount > 1 }
    val badge = listOfNotNull("Current".takeIf { row.current }, "In library".takeIf { row.ownedHint || row.catalog != null && owned != null },
        row.label?.takeIf(String::isNotBlank)).joinToString(" · ").ifBlank { null }
    val progress = item?.let { positions[it.id]?.takeUnless { it.reset == true }?.done }
    val open = {
        beforeOpen()
        when {
            row.catalog != null -> router.detail(row.catalog, source)
            item != null && row.details -> router.push(Route.libraryDetail(item.id, item))
            item != null -> open(item, source)
            else -> router.search(row.title)
        }
    }
    val options = actions + listOfNotNull(owned?.let { BookAction("Versions") { versions = true } })
    if (options.isNotEmpty()) GlassContextMenu(options, modifier, onClick = open) {
        Tile(row.title, row.author, row.cover, row.kind, source, Modifier.fillMaxWidth(), progress, badge, versionLabel)
    } else Tile(row.title, row.author, row.cover, row.kind, source, modifier, progress, badge, versionLabel, open)
    if (versions && owned != null) VersionsSheet(this, owned) { versions = false }
}

@Composable
internal fun AppModel.BookRail(
    title: String, rows: List<ShelfBook>, origin: String, horizontal: Int = 16, preview: Int = 18,
    libraryBacked: Boolean = false, beforeOpen: () -> Unit = {},
) {
    if (rows.isEmpty()) return
    val source = "$origin/$title"
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        ShelfHeading(title, {
            beforeOpen()
            router.push(Route.Page(title) { insets -> ShelfGrid(this@BookRail, rows, insets, source, libraryBacked) })
        }, Modifier.padding(horizontal = horizontal.dp))
        BookRailTiles(rows.take(preview), source, horizontal, beforeOpen)
    }
}

@Composable
internal fun AppModel.BookRailTiles(rows: List<ShelfBook>, source: String, horizontal: Int = 16,
                                     beforeOpen: () -> Unit = {}) {
    LazyRow(contentPadding = PaddingValues(horizontal = horizontal.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        items(rows.distinctBy { it.id }, key = { it.id }) { row ->
            ShelfTile(row, "$source/${row.id}", Modifier.width(LocalBookWindow.current.coverSize(116.dp)), beforeOpen)
        }
    }
}

@Composable
internal fun ShelfGrid(
    model: AppModel, rows: List<ShelfBook>, insets: PaddingValues, source: String, libraryBacked: Boolean = false,
    header: (@Composable () -> Unit)? = null, actions: ((LibraryItem) -> List<BookAction>)? = null,
    downloadedOnly: Boolean = false, series: Map<String, MangaSeries> = emptyMap(),
) {
    var query by rememberSaveable { mutableStateOf("") }
    var kind by rememberSaveable { mutableIntStateOf(0) }
    var status by rememberSaveable { mutableIntStateOf(0) }
    var sort by rememberSaveable { mutableStateOf("Default") }
    val byID = model.library.associateBy { it.id }
    val statuses = WorkStatus.entries
    val search = searchText(query)
    val folders = model.mangaFolders.filter { it.id in series }.associateBy { it.id }
    val chapters = folders.mapValues { (_, folder) ->
        folder.chapters.mapNotNull(byID::get).filter { !(model.offline || downloadedOnly) || model.local(it.id) != null }
    }
    val visible = rows.mapNotNull { row ->
        if (row.id in series) row.takeIf { !chapters[it.id].isNullOrEmpty() }
        else if (row.item == null) row
        else {
            val item = byID[row.item.id] ?: model.works.versions(row.item).firstOrNull()
            item?.let {
                val choices = model.works.versions(it).filter { candidate ->
                    !(model.offline || downloadedOnly) || model.local(candidate.id) != null
                }
                model.works.collapse(choices).firstOrNull()?.let { selected ->
                    libraryRow(selected).copy(label = row.label, current = row.current, details = row.details, ownedHint = row.ownedHint)
                }
            }
        }
    }.distinctBy { it.id }.filter { row ->
        (kind == 0 || row.kind == shelfKinds.getOrNull(kind - 1)) &&
            (status == 0 || row.item?.let(model::workStatus) == statuses.getOrNull(status - 1)) &&
            (search.isEmpty() || search in searchText("${row.title} ${row.author}"))
    }.let { matching ->
        when (sort) {
            "Title" -> matching.sortedBy { searchText(it.title) }
            "Author" -> matching.sortedBy { searchText(it.author) }
            "Newest" -> matching.sortedByDescending { row ->
                row.item?.let { item -> model.works.versions(item).maxOfOrNull { epochMillis(it.added) } }
                    ?: runCatching {
                        val date = if (row.year.length == 4) "${row.year}-01-01" else row.year
                        java.time.LocalDate.parse(date.take(10)).toEpochDay() * 86_400_000L
                    }.getOrDefault(0)
            }
            "Progress" -> matching.sortedByDescending { model.positions[it.item?.id]?.takeUnless { it.reset == true }?.done ?: 0.0 }
            else -> matching
        }
    }
    LivingCanvas {
        LazyVerticalGrid(GridCells.Adaptive(126.dp),
            Modifier.align(Alignment.TopCenter).adaptiveWidth(GalleryWidth).fillMaxSize(), contentPadding = merge(insets, 16),
            horizontalArrangement = Arrangement.spacedBy(14.dp), verticalArrangement = Arrangement.spacedBy(18.dp)) {
            item(span = { GridItemSpan(maxLineSpan) }) {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    header?.invoke()
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        Box(Modifier.weight(1f)) { SearchField(query, { query = it }, "Find a title or author") }
                        val sorts = listOf("Default", "Title", "Author") +
                            listOfNotNull("Newest".takeIf { libraryBacked || rows.any { it.year.isNotBlank() } },
                                "Progress".takeIf { libraryBacked })
                        GlassMenuButton(Icons.Default.SwapVert, "Sort titles", sorts.map {
                            BookAction(it, checked = sort == it) { sort = it }
                        })
                    }
                    Chips(listOf("All formats") + shelfKinds.map { it.filterLabel() }, kind, { kind = it })
                    if (libraryBacked) Chips(listOf("All statuses", "New", "Started", "Finished"), status, { status = it })
                }
            }
            if (visible.isEmpty()) item(span = { GridItemSpan(maxLineSpan) }) {
                EmptyView("No matching titles", Icons.Default.LibraryBooks)
            }
            items(visible, key = { it.id }) { row ->
                val folder = folders[row.id]
                if (folder != null) me.febsho.aiobooks.feature.library.SeriesFolderTile(
                    model, folder, chapters[row.id].orEmpty(), "$source/all/${row.id}")
                else model.ShelfTile(row, "$source/all/${row.id}", actions = row.item?.let { actions?.invoke(it) }.orEmpty())
            }
        }
    }
}
