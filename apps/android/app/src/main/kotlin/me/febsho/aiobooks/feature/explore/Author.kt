package me.febsho.aiobooks.feature.explore

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.grid.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Person
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.CancellationException
import me.febsho.aiobooks.core.*
import me.febsho.aiobooks.design.*
import me.febsho.aiobooks.kit.*
import me.febsho.aiobooks.shell.*

@Composable
internal fun AuthorPage(model: AppModel, name: String, insets: PaddingValues) {
    var catalog by remember(name) { mutableStateOf<AuthorCatalog?>(null) }
    var error by remember(name) { mutableStateOf<String?>(null) }
    var loading by remember(name) { mutableStateOf(false) }
    var retry by remember(name) { mutableIntStateOf(0) }
    var sort by remember(name) { mutableIntStateOf(0) }
    var dates by remember(name) { mutableStateOf(false) }
    val context = androidx.compose.ui.platform.LocalContext.current
    LaunchedEffect(name, model.saved.language, retry, model.offline) {
        if (model.offline) return@LaunchedEffect
        error = null
        loading = true
        try {
            catalog = model.client.author(name, model.saved.language)
        } catch (e: CancellationException) { throw e }
        catch (e: ClientError.http) {
            if (e.status == 404) {
                try {
                    val items = model.client.catalog(BookKind.audio, name).groups.flatMap { it.items }
                    catalog = AuthorCatalog(name, items.filter { book -> book.author.split(',').any { it.trim().equals(name, true) } })
                } catch (cancel: CancellationException) { throw cancel }
                catch (_: Exception) { catalog = AuthorCatalog(name, emptyList()) }
            } else error = errorMessage(e)
        } catch (e: Exception) { if (!model.expired(e)) error = errorMessage(e) }
        finally { loading = false }
    }
    val local = model.library.filter { it.author.split(',').any { author -> author.trim().equals(name, true) } }
        .filter { !model.offline || model.local(it.id) != null }.sortedBy { it.title.lowercase() }
    val sorted = catalog?.books.orEmpty().distinctBy { it.id }.let { books ->
        when (sort) {
            1 -> books.sortedByDescending { it.releaseDate }
            2 -> books.sortedWith(compareBy<Book> { it.authorSeries.isBlank() }.thenBy { it.authorSeries.lowercase() }
                .thenBy { it.seriesNumber ?: Double.MAX_VALUE }.thenBy { it.title.lowercase() })
            else -> books
        }
    }
    LazyVerticalGrid(GridCells.Adaptive(126.dp), Modifier.fillMaxSize(), contentPadding = merge(insets, 16),
        horizontalArrangement = Arrangement.spacedBy(14.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
        item(span = { GridItemSpan(maxLineSpan) }) {
            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    Heading(catalog?.name ?: name, Modifier.weight(1f))
                    GlassButton({ model.saved.follow(name) { (context as? MainActivity)?.requestAuthorNotifications() } },
                        enabled = !model.offline, prominent = !model.saved.follows(name)) {
                        Text(if (model.saved.follows(name)) "Following" else "Follow")
                    }
                }
                SegmentedControl(listOf("Popular", "Newest", "Series"), sort, { sort = it }, Modifier.fillMaxWidth())
                FormRow("Release dates", chevron = false) { IOSSwitch(dates, { dates = it }) }
            }
        }
        if (local.isNotEmpty()) item(span = { GridItemSpan(maxLineSpan) }) { Heading("In My Library") }
        items(local, key = { "owned/${it.id}" }) { item ->
            val source = "author/owned/${item.id}"
            val released = sorted.find { model.owned(it)?.id == item.id }?.releaseDate.orEmpty()
            AuthorCover(model, item.title, item.author, item.cover, item.kind, source, true, released.takeIf { dates }) {
                model.open(item, source)
            }
        }
        if (sorted.isNotEmpty()) {
            item(span = { GridItemSpan(maxLineSpan) }) { Heading("Books") }
            items(sorted, key = { "author/${it.id}" }) { book ->
                val source = "author/${book.id}"
                AuthorCover(model, book.title, book.author, book.cover, book.kind, source,
                    model.owned(book) != null, book.releaseDate.takeIf { dates }) { model.router.detail(book, source) }
            }
        } else item(span = { GridItemSpan(maxLineSpan) }) {
            when {
                loading -> LoadingView()
                error != null -> ErrorView(error.orEmpty()) { retry++ }
                model.offline -> Secondary("Catalog titles are available online.")
                else -> EmptyView("No catalog titles found", Icons.Default.Person)
            }
        }
    }
}

@Composable
private fun AuthorCover(model: AppModel, title: String, author: String, cover: String, kind: BookKind,
                        source: String, owned: Boolean, date: String?, open: () -> Unit) {
    Column(Modifier.clip(RoundedCornerShape(12.dp)).clickable(onClick = open), verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Box(Modifier.fillMaxWidth().aspectRatio(.70f), contentAlignment = Alignment.BottomCenter) {
            model.Cover(cover, title, author, kind, Modifier.fillMaxWidth(), source, pixelLimit = 450)
            if (!date.isNullOrBlank()) Text(date,
                Modifier.align(Alignment.TopEnd).padding(5.dp).background(Color.Black.copy(alpha = .8f), RoundedCornerShape(6.dp)).padding(4.dp),
                style = Theme.caption)
        }
        Text(title, minLines = 2, maxLines = 2, overflow = TextOverflow.Ellipsis, style = Theme.bookCaption)
        Secondary(author, lines = 1)
        if (owned) Text("In My Library", maxLines = 1, color = LocalAccent.current, style = Theme.caption)
    }
}
