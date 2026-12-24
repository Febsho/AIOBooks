package me.febsho.aiobooks.feature.explore

import androidx.compose.foundation.layout.*
import androidx.compose.runtime.*
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.withTimeoutOrNull
import me.febsho.aiobooks.core.*
import me.febsho.aiobooks.feature.catalog.catalogText
import me.febsho.aiobooks.kit.*
import me.febsho.aiobooks.shell.*

private data class RelatedSeed(
    val title: String, val author: String, val kind: BookKind, val catalogID: String?,
    val series: String?, val subjects: List<String>,
)

private fun names(value: String?) = value.orEmpty().split(',').map(String::trim).filter(String::isNotBlank)

private suspend fun AppModel.loadRelated(seed: RelatedSeed): RelatedTitles? = try {
    withTimeoutOrNull(30_000) {
        client.related(seed.title, seed.author, seed.kind, seed.catalogID, seed.series, seed.subjects)
    }
} catch (e: CancellationException) {
    throw e
} catch (e: Exception) {
    expired(e)
    null
}

/** Older servers still use the existing reading-order providers and catalog search. */
private suspend fun AppModel.legacyRelated(seed: RelatedSeed, series: String): RelatedTitles = coroutineScope {
    suspend fun <T> attempt(block: suspend () -> List<T>): List<T> = try {
        withTimeoutOrNull(30_000) { block() }.orEmpty()
    } catch (e: CancellationException) {
        throw e
    } catch (e: Exception) {
        expired(e)
        emptyList()
    }

    val order = async { attempt { ReadingOrder.shared.groups(series, seed.kind) } }
    val books = async {
        val subject = seed.subjects.firstOrNull() ?: names(seed.author).firstOrNull() ?: seed.title
        attempt { client.catalog(seed.kind, subject).groups.flatMap { it.items } } +
            attempt { client.catalog(seed.kind).groups.flatMap { it.items } }.filter { candidate ->
                candidate.author.isNotBlank() && candidate.author.equals(seed.author, true) ||
                    candidate.subjects.any { it.equals(subject, true) }
            }
    }
    val seriesBooks = async { attempt { client.catalog(seed.kind, series).groups.flatMap { it.items } } }
    val catalog = seriesBooks.await().filter { it.kind == seed.kind }
    val groups = order.await().map { group ->
        RelatedGroup(group.name, group.works.map { work ->
            RelatedWork(work.title, work.number?.toDouble(), book = catalog.firstOrNull { it.title.equals(work.title, true) })
        })
    }
    RelatedTitles(groups + RelatedGroup("Related series titles", catalog.filter { book ->
        groups.none { group -> group.works.any { it.title.equals(book.title, true) } }
    }.map { RelatedWork(it.title, book = it) }), books.await().filter { it.kind == seed.kind })
}

internal data class RelatedShelves(
    val title: String, val order: List<ShelfBook>, val similar: List<ShelfBook>, val source: String,
) {
    val isEmpty get() = order.isEmpty() && similar.isEmpty()
}

/** Load at the detail page level so scrolling the rows on and off screen keeps the results. */
@Composable
internal fun relatedShelves(model: AppModel, book: Book? = null, library: LibraryItem? = null): RelatedShelves {
    val owned = library ?: book?.let(model::owned)
    val kind = library?.kind ?: book?.kind ?: return RelatedShelves("", emptyList(), emptyList(), "")
    val title = library?.title ?: book?.title.orEmpty()
    val author = library?.author ?: book?.author.orEmpty()
    val series = book?.authorSeries?.takeIf(String::isNotBlank) ?: catalogText(book?.metadata?.get("Series"))
        ?: owned?.facets?.get("series")
    val subjects = (book?.subjects.orEmpty() + book?.genres.orEmpty() + names(owned?.facets?.get("genres"))).distinct()
    val seed = RelatedSeed(title, author, kind, book?.id, series, subjects)
    val seriesQuery = names(series).firstOrNull() ?: title.replace(Regex("""(?:,?\s*)(?:#|[Vv]ol\.?\s*)\d+\s*$"""), "")
    var response by remember(seed, model.offline) { mutableStateOf<RelatedTitles?>(null) }
    var fallback by remember(seed, model.offline) { mutableStateOf(model.offline) }
    LaunchedEffect(seed, model.offline) {
        if (!model.offline) {
            val result = model.loadRelated(seed)
            if (result != null) response = result
            else {
                fallback = true
                if (!model.needsSignIn && !model.offline) response = model.legacyRelated(seed, seriesQuery)
            }
        }
    }

    val local = model.works.collapse(model.library.filter { it.kind == kind && (!model.offline || model.local(it.id) != null) })
    fun isCurrent(candidateTitle: String, candidateAuthor: String) =
        searchText(title) == searchText(candidateTitle) &&
            (candidateAuthor.isBlank() || author.isBlank() || finishKey(title, author) == finishKey(candidateTitle, candidateAuthor))
    fun findLocal(value: String) = local.filter { searchText(it.title) == searchText(value) }.singleOrNull()
    val order = response?.order.orEmpty().flatMap { group ->
        group.works.map { work ->
            val number = work.number?.let { if (it % 1 == 0.0) "#${it.toLong()}" else "#$it" }
            val label = listOfNotNull(work.label.takeIf(String::isNotBlank), number?.takeUnless { it == work.label },
                group.name.takeUnless { it.equals("Reading order", true) || it == work.label })
                .joinToString(" · ").ifBlank { null }
            val catalog = work.book?.let { if (it.kind.rawValue.isBlank()) it.copy(kind = kind) else it }
            val item = catalog?.let(model::owned) ?: findLocal(work.title)
            val row = when {
                catalog != null -> model.catalogRow(catalog, label).copy(title = work.title)
                item != null -> libraryRow(item).copy(label = label, details = true)
                else -> ShelfBook("order/${work.title}", work.title, "", "", kind, label = label)
            }
            row.copy(current = catalog?.id?.let { it == book?.id } == true || isCurrent(work.title, catalog?.author ?: item?.author.orEmpty()),
                ownedHint = item != null)
        }
    }
    val localSeries = if (!fallback || seriesQuery.isBlank()) emptyList() else local.filter {
        names(it.facets["series"]).any { name -> name.equals(seriesQuery, true) } ||
            (kind in listOf(BookKind.comic, BookKind.manga) && it.title.contains(seriesQuery, true))
    }.sortedWith(compareBy<LibraryItem> { seriesNumber(it) ?: Double.MAX_VALUE }.thenBy { it.title })
        .map { libraryRow(it).copy(current = isCurrent(it.title, it.author), details = true, ownedHint = true) }
    val localSimilar = if (!fallback) emptyList() else local.filter { item ->
        !isCurrent(item.title, item.author) && (names(author).any { name -> names(item.author).any { it.equals(name, true) } } ||
            names(item.facets["genres"]).any { genre -> subjects.any { it.equals(genre, true) } })
    }.map { libraryRow(it).copy(details = true, ownedHint = true) }

    val readingOrder = (order + localSeries).distinctBy { searchText(it.title) to it.kind }
    val similar = (response?.similar.orEmpty().filterNot { isCurrent(it.title, it.author) }
        .map { model.catalogRow(if (it.kind.rawValue.isBlank()) it.copy(kind = kind) else it) } + localSimilar)
        .distinctBy { workKey(it.kind, finishKey(it.title, it.author)) }
    return RelatedShelves(title, readingOrder, similar, response?.source.orEmpty())
}

@Composable
internal fun ExploreLinks(model: AppModel, rows: RelatedShelves, beforeNavigate: () -> Unit = {}) {
    if (rows.isEmpty) return
    Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
        model.BookRail("Reading order", rows.order, "related/${rows.title}", horizontal = 0,
            libraryBacked = rows.order.all { it.item != null }, beforeOpen = beforeNavigate)
        model.BookRail("More like this", rows.similar, "related/${rows.title}", horizontal = 0,
            libraryBacked = rows.similar.all { it.item != null }, beforeOpen = beforeNavigate)
        if (rows.source.isNotBlank()) Secondary(rows.source)
    }
}
