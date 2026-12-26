package me.febsho.aiobooks.feature.library

import android.content.Intent
import android.net.Uri
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material.icons.automirrored.filled.LibraryBooks
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import me.febsho.aiobooks.core.*
import me.febsho.aiobooks.design.*
import me.febsho.aiobooks.kit.*
import me.febsho.aiobooks.shell.*

private val statuses = listOf("reading" to "In progress", "planned" to "Planned", "completed" to "Completed",
    "paused" to "Paused and dropped")

private fun plain(text: String) = java.text.Normalizer.normalize(text, java.text.Normalizer.Form.NFKD).lowercase()
    .replace(Regex("""\p{M}"""), "").replace(Regex("""\([^)]*\)|\[[^\]]*\]"""), " ")
    .replace(Regex("""[^\p{L}\p{N}]+"""), " ").trim()

private fun localCopy(model: AppModel, entry: TrackerEntry): LibraryItem? {
    model.library.find { it.id in entry.local }?.let { return it }
    val names = (entry.names + entry.title).map(::plain).toSet()
    val words = entry.authors.flatMap { plain(it).split(" ") }.toSet()
    return model.library.find { item ->
        val main = item.title.split(Regex(""":| [-–—] """)).first()
        item.kind in entry.kinds && listOf(item.title, main).map(::plain).any { it.isNotEmpty() && it in names } &&
            (words.isEmpty() || item.author.isEmpty() || item.author.split(",").any {
                plain(it).split(" ").last() in words
            })
    }
}

/** The reading list of a connected tracker, matched against the titles on the server. */
@Composable
fun TrackerList(model: AppModel, service: TrackerService, query: String, insets: PaddingValues,
    modifier: Modifier = Modifier, header: @Composable () -> Unit) {
    var entries by remember(service) { mutableStateOf<List<TrackerEntry>?>(null) }
    var error by remember(service) { mutableStateOf<String?>(null) }
    var attempt by remember(service) { mutableIntStateOf(0) }
    var lookup by remember(service) { mutableStateOf<String?>(null) }
    val name = if (service == TrackerService.anilist) "AniList" else "Hardcover"
    val context = LocalContext.current
    LaunchedEffect(service, attempt) {
        error = null
        try { entries = model.client.trackerList(service).entries.distinctBy { it.id } }
        catch (e: CancellationException) { throw e }
        catch (e: Exception) { if (!model.expired(e)) error = errorMessage(e) }
    }
    fun discover(entry: TrackerEntry) {
        if (lookup != null) return
        model.scope.launch {
            if (BookKind.manga in entry.kinds) {
                lookup = entry.title
                try {
                    val books = model.client.catalog(BookKind.manga, entry.title).groups.firstOrNull()?.items.orEmpty()
                    val names = (entry.names + entry.title).map(::plain).toSet()
                    val book = books.find { plain(it.title) in names } ?: books.firstOrNull()
                    if (book != null) { model.router.detail(book, "tracker/${entry.id}"); return@launch }
                } catch (e: CancellationException) { throw e }
                catch (e: Exception) { if (model.expired(e)) return@launch }
                finally { lookup = null }
            }
            model.router.search(entry.title)
        }
    }
    val search = query.trim().lowercase()
    val matches = entries.orEmpty().filter {
        search.isEmpty() || (listOf(it.title) + it.names + it.authors).joinToString(" ").lowercase().contains(search)
    }
    LazyColumn(modifier.fillMaxSize(), contentPadding = merge(insets, 16), verticalArrangement = Arrangement.spacedBy(14.dp)) {
        item { header() }
        lookup?.let { item { LoadingView("Looking up “$it” …") } }
        val failure = error
        when {
            failure != null -> item { ErrorView(failure) { attempt++ } }
            entries == null -> item { ShelfLoading() }
            matches.isEmpty() -> item {
                EmptyView(if (search.isEmpty()) "Your list is empty." else "No matching titles.",
                    androidx.compose.material.icons.Icons.AutoMirrored.Filled.LibraryBooks) {
                    GlassButton({ model.router.select(AppTab.discovery) }) { Text("Open Discovery") }
                }
            }
            else -> {
                item { Secondary("${matches.size} ${if (matches.size == 1) "title" else "titles"} on $name") }
                statuses.forEach { (status, label) ->
                    val group = matches.filter { it.status == status }
                    if (group.isNotEmpty()) {
                        item(status) { Heading("$label · ${group.size}") }
                        items(group, key = { "$status/${it.id}" }) { entry ->
                            val item = localCopy(model, entry)
                            val source = "tracker/${service.rawValue}/${entry.id}"
                            Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(18.dp))
                                .background(Color.White.copy(alpha = .07f)).padding(14.dp),
                                verticalArrangement = Arrangement.spacedBy(12.dp)) {
                                Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                                    model.Cover(entry.cover, entry.title, entry.authors.joinToString(", "),
                                        item?.kind ?: entry.kinds.firstOrNull() ?: BookKind.ebook,
                                        Modifier.width(68.dp).clickable { if (item != null) model.open(item, source) else discover(entry) },
                                        source)
                                    Column(verticalArrangement = Arrangement.spacedBy(5.dp)) {
                                        Text(entry.title, fontWeight = FontWeight.SemiBold)
                                        if (entry.authors.isNotEmpty()) Secondary(entry.authors.joinToString(", "))
                                        if (entry.progress.isNotEmpty()) Secondary(entry.progress)
                                        entry.percent?.takeIf { it.isFinite() }?.let { value ->
                                            LinearProgressIndicator({ value.toFloat().coerceIn(0f, 1f) }, Modifier.fillMaxWidth())
                                        }
                                    }
                                }
                                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                    if (item != null) GlassButton({ model.open(item, source) }) {
                                        Text(if (item.kind == BookKind.audio) "▶ Listen" else "Read")
                                    }
                                    GlassButton({ discover(entry) }) {
                                        Text(if (BookKind.manga in entry.kinds) "Get chapters" else "Find sources")
                                    }
                                    if (entry.url.startsWith("https://")) GlassButton({
                                        context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(entry.url)))
                                    }) { Text("↗") }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
