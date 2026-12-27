package me.febsho.aiobooks.feature.catalog

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shadow
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import me.febsho.aiobooks.core.*
import me.febsho.aiobooks.design.*
import me.febsho.aiobooks.kit.*
import me.febsho.aiobooks.shell.*

/** The first rows of a Discovery page: what you began, what fits you and the chart of the day. */
@Composable
internal fun DiscoveryPicks(model: AppModel, kind: BookKind, groups: List<CatalogGroup>) {
    Column(verticalArrangement = Arrangement.spacedBy(16.dp)) {
        val started = model.works.collapse(model.library)
            .filter { item ->
                item.kind == kind && model.positions[item.id]?.let { it.reset != true } == true &&
                    !model.saved.isSetAside(item)
            }
            .sortedByDescending { model.positions[it.id]?.at ?: 0L }
        model.BookRail("Continue", started.map { libraryRow(it) }, "discovery/continue", libraryBacked = true)

        val forYou = remember(groups, model.library, model.saved.state) { forYou(model, groups) }
        if (forYou.size >= 4) model.BookShelf("For you", forYou, "discovery/foryou")

        val chart = listOf("Top 10", "Most Popular", "Trending", "Popular").firstNotNullOfOrNull { prefix ->
            groups.firstOrNull { it.title.startsWith(prefix) && it.items.isNotEmpty() }
        }?.items?.distinctBy { it.id }?.take(10).orEmpty()
        if (chart.size >= 5) NumberedRail(model, chart)
    }
}

/** Titles by authors you have or wished for, then titles in the same genres. */
private fun forYou(model: AppModel, groups: List<CatalogGroup>): List<Book> {
    val wished = model.saved.state?.wishlist.orEmpty()
    val authors = (model.library.map { it.author } + wished.map { it.author })
        .filter { it.isNotBlank() }.map { it.lowercase() }.toSet()
    val genres = wished.flatMap { it.subjects }.map { it.lowercase() }.toSet()
    if (authors.isEmpty() && genres.isEmpty()) return emptyList()
    val books = groups.flatMap { it.items }.distinctBy { it.id }.filter { model.owned(it) == null }
    val (byAuthor, rest) = books.partition { it.author.lowercase() in authors }
    return (byAuthor + rest.filter { book -> book.subjects.any { it.lowercase() in genres } }).take(24)
}

/** The chart with a large number beside each cover. */
@Composable
private fun NumberedRail(model: AppModel, books: List<Book>) {
    val width = LocalBookWindow.current.coverSize(112.dp)
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Heading("Top ${books.size} today", Modifier.padding(horizontal = 16.dp))
        LazyRow(contentPadding = PaddingValues(horizontal = 16.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            itemsIndexed(books, key = { _, book -> book.id }) { index, book ->
                val source = "discovery/top/${book.id}"
                Row(Modifier.clickable { model.router.detail(book, source) }.semantics {
                    contentDescription = "Number ${index + 1}: ${book.title}"
                }, verticalAlignment = Alignment.Bottom, horizontalArrangement = Arrangement.spacedBy((-14).dp)) {
                    Text("${index + 1}", style = TextStyle(fontSize = 104.sp, fontWeight = FontWeight.Black,
                        color = Color.White.copy(alpha = .28f), shadow = Shadow(Color.Black, Offset(3f, 3f), 8f)))
                    model.Cover(book.cover, book.title, book.author, book.kind,
                        Modifier.width(width).padding(bottom = 14.dp), source, pixelLimit = 520)
                }
            }
        }
    }
}
