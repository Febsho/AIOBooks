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
import me.febsho.aiobooks.feature.explore.ExploreMode
import me.febsho.aiobooks.feature.explore.exploreRoute
import me.febsho.aiobooks.kit.*
import me.febsho.aiobooks.shell.*

/** Details of a title in the library: cover, facets, files and related titles. */
@Composable
fun BookDetails(model: AppModel, item: LibraryItem, onDismiss: () -> Unit) {
    var metadata by remember(item.id) { mutableStateOf<Metadata>(emptyMap()) }
    LaunchedEffect(item.id) {
        if (!model.offline) try { metadata = model.client.readMetadata(item.id).values }
        catch (e: CancellationException) { throw e } catch (e: Exception) { model.expired(e) }
    }
    BookSheet(onDismiss) {
        Column(Modifier.verticalScroll(rememberScrollState()).padding(horizontal = 20.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp)) {
            model.Cover(item.cover, item.title, item.author, item.kind,
                Modifier.width(200.dp).align(Alignment.CenterHorizontally))
            Heading(item.title)
            item.author.split(',').map(String::trim).filter(String::isNotBlank).forEach { author ->
                Text(author, Modifier.clickable {
                    onDismiss()
                    model.router.push(exploreRoute(model, author, ExploreMode.Author))
                }, color = LocalAccent.current)
            }
            if (model.router.media == null) GlassButton({ onDismiss(); model.open(item) }, prominent = true) {
                Text(if (item.kind == BookKind.audio) "Play" else "Read")
            }
            val action = model.finishAction(item)
            GlassButton(action.perform) { Text(action.title) }
            SwitchFormatButton(model, item)
            metadata["description"]?.let { Text(it) }
            (item.facets + metadata.filterKeys { it !in listOf("description", "title", "author") })
                .filterValues { it.isNotEmpty() }.toSortedMap()
                .forEach { (key, value) -> Secondary("${key.replaceFirstChar { it.uppercase() }}: $value") }
            Heading("Files")
            item.files.forEach { Secondary(it.name) }
            ExploreLinks(model, Book(id = item.id, kind = item.kind, title = item.title, author = item.author, cover = item.cover))
        }
    }
}
