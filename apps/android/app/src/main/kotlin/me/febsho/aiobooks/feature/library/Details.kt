package me.febsho.aiobooks.feature.library

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.clickable
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.CancellationException
import me.febsho.aiobooks.core.*
import me.febsho.aiobooks.design.*
import me.febsho.aiobooks.feature.explore.ExploreLinks
import me.febsho.aiobooks.feature.explore.relatedShelves
import me.febsho.aiobooks.feature.explore.authorRoute
import me.febsho.aiobooks.kit.*
import me.febsho.aiobooks.shell.*

@Composable
internal fun LibraryDetailsPage(model: AppModel, original: LibraryItem, insets: PaddingValues) {
    val current = model.library.find { it.id == original.id } ?: model.works.versions(original).firstOrNull()
    val item = current?.let { book ->
        model.works.collapse(model.works.versions(book).filter { !model.offline || model.local(it.id) != null }).firstOrNull()
    }
    LaunchedEffect(item?.cover) {
        item?.cover?.takeIf(String::isNotBlank)?.let { model.lastOpenedCover = it }
    }
    val related = relatedShelves(model, library = item)
    Page(insets, maxWidth = DetailWidth) {
        item {
            if (item == null) Secondary("This title is no longer in your library.")
            else DetailsContent(model, item)
        }
        if (!related.isEmpty) item { ExploreLinks(model, related) }
    }
}

@Composable
fun BookDetails(model: AppModel, item: LibraryItem, onDismiss: () -> Unit) {
    val selected = model.works.preferred(item)
    val related = relatedShelves(model, library = selected)
    fun navigate() {
        onDismiss()
        model.router.media = null
    }
    BookSheet(onDismiss) {
        Column(Modifier.verticalScroll(rememberScrollState()).padding(horizontal = 20.dp, vertical = 12.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp)) {
            DetailsContent(model, selected, beforeNavigate = ::navigate, beforePlay = onDismiss)
            ExploreLinks(model, related, beforeNavigate = ::navigate)
        }
    }
}

@Composable
private fun DetailsContent(model: AppModel, item: LibraryItem, beforeNavigate: () -> Unit = {},
                           beforePlay: () -> Unit = {}) {
    var metadata by remember(item.id) { mutableStateOf<Metadata>(emptyMap()) }
    LaunchedEffect(item.id, model.offline) {
        if (!model.offline) try { metadata = model.client.readMetadata(item.id).values }
        catch (e: CancellationException) { throw e } catch (e: Exception) { model.expired(e) }
    }
    var coverChoices by remember(item.id) { mutableStateOf(false) }
    DetailColumns(spacing = 12.dp, cover = { modifier ->
        model.Cover(item.cover, item.title, item.author, item.kind, modifier.width(200.dp),
            chapter = item.takeIf { it.chapter != null },
            fallback = model.mangaFolders.firstOrNull { it.id == item.chapter?.id }?.cover.orEmpty())
    }, side = {
        (item.facets + metadata.filterKeys { it !in listOf("description", "title", "author") })
            .filterValues { it.isNotEmpty() }.toSortedMap()
            .forEach { (key, value) -> Secondary("${key.replaceFirstChar { it.uppercase() }}: $value") }
        Heading("Files")
        item.files.forEach { Secondary(it.name) }
    }) {
        Heading(item.title)
        item.author.split(',').map(String::trim).filter(String::isNotBlank).forEach { author ->
            Text(author, Modifier.clickable {
                beforeNavigate()
                model.router.push(authorRoute(model, author, item.kind))
            }.padding(vertical = 5.dp), color = LocalAccent.current)
        }
        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            if (model.router.media == null) GlassButton({ beforePlay(); model.requestPlay(item) }, prominent = true) {
                Text(if (item.kind == BookKind.audio) "Listen" else "Read")
            }
            VersionsButton(model, item)
            StarRow(model, item)
            val action = model.finishAction(item)
            GlassButton(action.perform) { Text(action.title) }
            if (!model.offline) GlassButton({ coverChoices = true }) { Text("Choose cover") }
        }
        SwitchFormatButton(model, item)
        metadata["description"]?.let { Text(it) }
    }
    if (coverChoices) CoverChoices(model, item.id, item.title, item.author, item.kind, item.cover) { coverChoices = false }
}
