package me.febsho.aiobooks.feature.home

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Download
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import me.febsho.aiobooks.core.AppModel
import me.febsho.aiobooks.core.Cover
import me.febsho.aiobooks.design.*
import me.febsho.aiobooks.kit.*
import me.febsho.aiobooks.shell.Heading

/** What comes after a started title but is not in the library yet. */
private data class Upcoming(val key: String, val title: String, val note: String, val cover: String,
                            val kind: BookKind, val open: () -> Unit)

private val authorBooks = mutableMapOf<String, List<Book>>()

private fun nameKey(value: String) = value.lowercase().filter(Char::isLetterOrDigit)

private suspend fun upcoming(model: AppModel, item: LibraryItem): Upcoming? {
    val chapter = item.chapter
    if (chapter != null) {
        val number = (chapter.number?.toDoubleOrNull() ?: return null).toInt() + 1
        if (model.library.any { it.chapter?.id == chapter.id && it.chapter?.number?.toDoubleOrNull()?.toInt() == number }) return null
        return Upcoming("${chapter.id}:$number", chapter.title, "Chapter $number", item.cover, item.kind) {
            model.scope.launch {
                try {
                    val found = model.client.findChapter(chapter.id, number.toString())
                    model.router.detail(found.book, chapter = found.number)
                } catch (e: CancellationException) { throw e }
                catch (e: Exception) { if (!model.expired(e)) model.report(e) }
            }
        }
    }
    if (nextInSeries(item, model.library) != null) return null
    val series = nameKey(seriesLabel(item))
    val current = seriesNumber(item) ?: return null
    val author = item.author.substringBefore(',').trim()
    if (series.isEmpty() || author.isEmpty()) return null
    val books = authorBooks[author + item.kind] ?: try {
        model.client.author(author, model.saved.language, item.kind).books.also { authorBooks[author + item.kind] = it }
    } catch (e: CancellationException) { throw e }
    catch (_: Exception) { return null }
    val next = books.filter { nameKey(it.authorSeries) == series && (it.seriesNumber ?: 0.0) > current }
        .minByOrNull { it.seriesNumber ?: Double.MAX_VALUE } ?: return null
    if (model.library.any { it.kind == item.kind && nameKey(it.title) == nameKey(next.title) }) return null
    return Upcoming(next.id, next.title, "Not downloaded", next.cover, item.kind) { model.router.detail(next) }
}

@Composable
internal fun UpcomingShelf(model: AppModel, started: List<LibraryItem>, heading: Boolean) {
    var found by remember { mutableStateOf(emptyList<Upcoming>()) }
    val ids = started.take(6).map { it.id }
    LaunchedEffect(ids, model.library, model.offline) {
        found = if (model.offline) emptyList()
        else started.take(6).mapNotNull { upcoming(model, it) }.distinctBy { it.key }
    }
    if (found.isEmpty()) return
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        if (heading) Heading("Next up", Modifier.padding(horizontal = 16.dp))
        LazyRow(contentPadding = PaddingValues(horizontal = 16.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            items(found, key = { it.key }) { next ->
                Column(Modifier.width(116.dp).clickable(role = Role.Button, onClick = next.open),
                    verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Box(contentAlignment = Alignment.BottomEnd) {
                        model.Cover(next.cover, next.title, "", next.kind, Modifier.fillMaxWidth())
                        Icon(Icons.Default.Download, "Download", Modifier.padding(6.dp).size(24.dp), tint = LocalAccent.current)
                    }
                    Text(next.title, style = Theme.bookCaption, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    Text(next.note, color = Theme.secondary, style = Theme.caption)
                }
            }
        }
    }
}
