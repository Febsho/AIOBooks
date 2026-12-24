package me.febsho.aiobooks.feature.explore

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.Search
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import java.util.Locale
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import me.febsho.aiobooks.core.*
import me.febsho.aiobooks.design.*
import me.febsho.aiobooks.feature.catalog.*
import me.febsho.aiobooks.feature.library.BookDetails
import me.febsho.aiobooks.kit.*
import me.febsho.aiobooks.shell.*

sealed class ExploreMode {
    data object Author : ExploreMode()
    data class Series(val kind: BookKind) : ExploreMode()
    data class Similar(val kind: BookKind, val title: String, val author: String) : ExploreMode()

    val kinds get() = when (this) {
        Author -> listOf(BookKind.ebook, BookKind.audio, BookKind.comic, BookKind.manga)
        is Series -> if (kind == BookKind.ebook || kind == BookKind.audio) listOf(BookKind.ebook, BookKind.audio) else listOf(kind)
        is Similar -> listOf(kind)
    }
}

private class Entry(val item: LibraryItem?, val book: Book?, val title: String, val number: Int? = null,
                    val editions: List<String> = emptyList()) {
    val author get() = item?.author ?: book?.author.orEmpty()
    val languages: Set<String> get() {
        val codes = (listOfNotNull(item?.language, book?.catalogLang, catalogText(book?.metadata?.get("Language"))) +
            (book?.localizedTitles?.keys ?: emptySet()) + editions).map { it.lowercase() }.filter { it.isNotEmpty() }
        val aliases = mapOf("ger" to "de", "fre" to "fr", "dut" to "nl", "chi" to "zh", "eng" to "en", "spa" to "es",
            "ita" to "it", "jpn" to "ja", "por" to "pt", "rus" to "ru", "pol" to "pl")
        return codes.map { code -> catalogLanguages.firstOrNull { it.second.lowercase() == code }?.first
            ?: aliases[code] ?: code.take(2) }.toSet()
    }
}

private fun names(value: String?) = value.orEmpty().split(",").map { it.trim() }.filter { it.isNotEmpty() }
private fun same(a: String, b: String) = a.equals(b, true)

/** Loads and groups what belongs to one author, series or "more like this" query. */
@Stable
private class Explore(val model: AppModel, val query: String, val mode: ExploreMode) {
    var books by mutableStateOf<List<Book>>(emptyList())
    var editions by mutableStateOf<Map<String, List<String>>>(emptyMap())
    var groups by mutableStateOf<List<ReadingGroup>>(emptyList())
    var loading by mutableStateOf(true)
    var failed by mutableStateOf(false)

    private fun matches(title: String, author: String, facets: Map<String, String>) = when (mode) {
        ExploreMode.Author -> names(author).any { same(it, query) }
        is ExploreMode.Series -> names(facets["series"]).any { same(it, query) } || title.contains(query, true)
        is ExploreMode.Similar -> !same(title, mode.title) &&
            (names(mode.author).any { it in names(author) } || query in names(facets["genres"]))
    }

    suspend fun load() {
        if (model.offline) { loading = false; return }
        failed = false
        suspend fun attempt(block: suspend () -> List<Book>): List<Book> = try { block() }
            catch (e: CancellationException) { throw e }
            catch (e: Exception) { failed = true; model.expired(e); emptyList() }
        suspend fun shelves(kind: BookKind) = model.client.catalog(kind, null).groups.flatMap { it.items }
        coroutineScope {
            val order = async {
                if (mode is ExploreMode.Series) try { groups = ReadingOrder.shared.groups(query, mode.kind) }
                catch (e: CancellationException) { throw e } catch (e: Exception) { failed = true }
            }
            val searches = mode.kinds.map { kind -> async {
                attempt { model.client.catalog(kind, query).groups.firstOrNull()?.items.orEmpty() }
            } }.toMutableList()
            // Manga search is title-based. Include matching credits from the existing discovery shelves.
            if (mode == ExploreMode.Author) searches += async { attempt { shelves(BookKind.manga) } }
            if (mode is ExploreMode.Similar) searches += async { attempt {
                shelves(mode.kind).filter { query in it.subjects || (mode.author.isNotEmpty() && it.author == mode.author) }
            } }
            var found = searches.awaitAll().flatten().distinctBy { it.id }
            if (mode == ExploreMode.Author) found = found.filter { matches(it.title, it.author, emptyMap()) }
            books = found
            order.await()
        }
        if (books.any { it.id.startsWith("/works/") }) {
            // Similarity queries may be subjects. Only pass a creator name in that case.
            val name = if (mode is ExploreMode.Similar) names(mode.author).firstOrNull().orEmpty() else query
            try { editions = ReadingOrder.shared.editionLanguages(name) }
            catch (e: CancellationException) { throw e } catch (e: Exception) {}
        }
        loading = false
    }

    fun sections(): List<Pair<String, List<Entry>>> {
        val result = mutableListOf<Pair<String, List<Entry>>>()
        for (kind in mode.kinds) {
            val library = model.library.filter { it.kind == kind }
            val byTitle = library.groupBy { it.title.lowercase() }
            val rows = library.filter { matches(it.title, it.author, it.facets) }
                .map { Entry(it, null, it.title) }.toMutableList()
            for (book in books.filter { it.kind == kind }) {
                if (mode is ExploreMode.Similar && same(book.title, mode.title)) continue
                if (rows.any { same(it.title, book.title) && same(it.author, book.author) }) continue
                val item = FormatHandoff.uniqueItem(book.title, book.author, kind, byTitle[book.title.lowercase()].orEmpty())
                rows += Entry(item, book, book.title, editions = editions[book.id].orEmpty())
            }
            val format = kind.label()
            for (group in groups) {
                val entries = group.works.map { work ->
                    val match = rows.firstOrNull { same(it.title, work.title) }
                    val owned = byTitle[work.title.lowercase()].orEmpty()
                    Entry(owned.singleOrNull() ?: match?.item, match?.book, work.title, work.number, match?.editions.orEmpty())
                }
                result += (if (kind == BookKind.manga) group.name else "${group.name} · $format") to entries
                rows.removeAll { row -> group.works.any { same(row.title, it.title) } }
            }
            if (rows.isNotEmpty()) result += (if (mode is ExploreMode.Series) "Unordered matches · $format" else format) to rows
        }
        return result
    }
}

private fun languageOf(model: AppModel) = model.app.storage.getString("explore.language", "").orEmpty()

fun exploreRoute(model: AppModel, query: String, mode: ExploreMode) = Route.Page(
    if (mode is ExploreMode.Similar) "More like this" else query) { insets ->
    if (mode == ExploreMode.Author) AuthorPage(model, query, insets) else ExploreList(model, query, mode, insets)
}

@Composable
private fun AppModel.EntryCover(entry: Entry, modifier: Modifier, source: String) {
    val item = entry.item
    val book = entry.book
    if (item != null) Cover(item.cover, item.title, item.author, item.kind, modifier, source)
    else if (book != null) Cover(book.cover, book.title, book.author, book.kind, modifier, source)
    else Box(modifier.aspectRatio(2f / 3), contentAlignment = Alignment.Center) { Icon(Icons.Default.Search, null) }
}

/** The full page behind a shelf heading or an author name. */
@Composable
private fun ExploreList(model: AppModel, query: String, mode: ExploreMode, insets: PaddingValues) {
    val state = remember(query, mode) { Explore(model, query, mode) }
    var language by remember { mutableStateOf(languageOf(model)) }
    var details by remember { mutableStateOf<LibraryItem?>(null) }
    LaunchedEffect(state) { state.load() }
    val all = state.sections()
    val codes = (listOf("", "de", "en") + all.flatMap { s -> s.second.flatMap { it.languages } }.sorted() + language).distinct()
    val visible = all.map { s -> s.first to s.second.filter { language.isEmpty() || language in it.languages } }
    Page(insets) {
        item {
            MenuPicker("Language", language, codes.map { code ->
                code to if (code.isEmpty()) "All" else Locale.forLanguageTag(code).getDisplayLanguage(Locale.ENGLISH).ifEmpty { code }
            }) { language = it; model.app.storage.edit().putString("explore.language", it).apply() }
        }
        if (language.isNotEmpty()) item { Secondary("Only known matches are shown. Open Library languages refer to available editions.") }
        if (mode is ExploreMode.Series) item {
            Secondary(when (mode.kind) {
                BookKind.manga -> "AniList · Direct relationships. Titles within each group are alphabetical."
                BookKind.comic -> "Wikidata · Numbered issues only. Crossover events may be incomplete."
                else -> "Wikidata · Series order applies to the works. Search the catalog to check edition availability."
            })
        }
        if (state.loading) item { LoadingView() }
        if (state.failed) item { Secondary("Some results are unavailable.") }
        if (!state.loading && visible.all { it.second.isEmpty() }) item { Secondary("No matching titles.") }
        visible.filter { it.second.isNotEmpty() }.forEach { (title, entries) ->
            item(title) {
                FormSection(header = title) {
                    entries.forEachIndexed { i, entry ->
                        Row(Modifier.fillMaxWidth().clickable {
                            val item = entry.item
                            val book = entry.book
                            if (item != null) details = item
                            else if (book != null) model.router.detail(book, "explore/${book.id}")
                            else model.router.search(entry.title)
                        }.padding(12.dp), horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
                            if (entry.item != null || entry.book != null) model.EntryCover(entry, Modifier.width(44.dp), "explore/$title/$i")
                            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                                Text((entry.number?.let { "$it. " } ?: "") + entry.title, style = Theme.bookCaption, color = Color.White)
                                if (entry.item == null && entry.book == null) Secondary("Search catalog")
                                if (entry.author.isNotEmpty()) Secondary(entry.author)
                                if (entry.item != null) Text("✓ In Library", style = Theme.caption, color = LocalAccent.current)
                            }
                        }
                    }
                }
            }
        }
    }
    details?.let { BookDetails(model, it) { details = null } }
}

@Composable
private fun Shelf(model: AppModel, query: String, mode: ExploreMode, title: String) {
    val state = remember(query, mode) { Explore(model, query, mode) }
    var details by remember { mutableStateOf<LibraryItem?>(null) }
    val language = languageOf(model)
    LaunchedEffect(state) { state.load() }
    val entries = state.sections().flatMap { it.second }.filter { language.isEmpty() || language in it.languages }.take(30)
    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Row(Modifier.clickable { model.router.push(exploreRoute(model, query, mode)) }, verticalAlignment = Alignment.CenterVertically) {
            Heading(title, Modifier.weight(1f, fill = false))
            Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, null)
        }
        if (state.loading) LoadingView()
        if (!state.loading && entries.isEmpty()) Secondary(if (state.failed) "Couldn’t load this row." else "Nothing found yet.")
        LazyRow(horizontalArrangement = Arrangement.spacedBy(14.dp)) {
            items(entries.size) { i ->
                val entry = entries[i]
                Column(Modifier.width(104.dp).clickable {
                    val item = entry.item
                    val book = entry.book
                    if (item != null) details = item
                    else if (book != null) model.router.detail(book, "shelf/$title/${book.id}")
                    else model.router.search(entry.title)
                }, verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Box(Modifier.size(104.dp, 156.dp), contentAlignment = Alignment.BottomCenter) {
                        model.EntryCover(entry, Modifier.fillMaxWidth(), "shelf/$title/$i")
                    }
                    Text((entry.number?.let { "$it. " } ?: "") + entry.title, style = Theme.caption, color = Color.White,
                        minLines = 2, maxLines = 2)
                    if (entry.item != null) Secondary("✓ In Library")
                }
            }
        }
    }
    details?.let { BookDetails(model, it) { details = null } }
}

/** Series and similar titles below a detail page. */
@Composable
fun ExploreLinks(model: AppModel, book: Book) {
    val owned = FormatHandoff.uniqueItem(book.title, book.author, book.kind, model.library)
    val series = names(catalogText(book.metadata["Series"]) ?: owned?.facets?.get("series"))
    val base = book.title.replace(Regex("""(?:,?\s*)(?:#|[Vv]ol\.?\s*)\d+\s*$"""), "")
    val visual = book.kind == BookKind.comic || book.kind == BookKind.manga
    Column(verticalArrangement = Arrangement.spacedBy(18.dp)) {
        series.ifEmpty { listOf(base) }.forEach { name ->
            Shelf(model, name, ExploreMode.Series(book.kind), (if (visual) "Reading order · " else "Series · ") + name)
        }
        Shelf(model, book.subjects.firstOrNull() ?: owned?.facets?.get("genres")?.let { names(it).firstOrNull() }
            ?: names(book.author).firstOrNull() ?: book.title,
            ExploreMode.Similar(book.kind, book.title, book.author), "More like this")
    }
}
