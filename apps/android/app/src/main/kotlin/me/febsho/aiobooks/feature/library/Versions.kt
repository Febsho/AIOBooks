package me.febsho.aiobooks.feature.library

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import me.febsho.aiobooks.core.*
import me.febsho.aiobooks.design.*
import me.febsho.aiobooks.kit.*
import me.febsho.aiobooks.shell.*

@Composable
internal fun VersionsButton(model: AppModel, item: LibraryItem) {
    var showing by remember { mutableStateOf(false) }
    val count = model.works.versions(item).size
    if (count > 0) GlassButton({ showing = true }) { Text("Versions · $count") }
    if (showing) VersionsSheet(model, item) { showing = false }
}

@Composable
internal fun VersionsSheet(model: AppModel, item: LibraryItem, close: () -> Unit) {
    val versions = model.works.versions(item)
    val selected = model.works.preferred(item)
    var deleting by remember { mutableStateOf<LibraryItem?>(null) }
    var busy by remember { mutableStateOf(false) }
    LaunchedEffect(versions.isEmpty()) { if (versions.isEmpty()) close() }
    BookSheet(close) {
        Column(Modifier.padding(horizontal = 20.dp, vertical = 8.dp)) {
            Heading("Versions")
            Secondary(item.title)
        }
        LazyColumn(contentPadding = PaddingValues(bottom = 16.dp)) {
            items(versions, key = { it.id }) { version ->
                val format = version.files.map { it.ext.trimStart('.').uppercase() }.filter(String::isNotBlank).distinct()
                val subtitle = version.version?.takeIf(String::isNotBlank)
                    ?: (format + listOfNotNull(version.facets["narrator"], version.facets["size"])).joinToString(" · ")
                FormRow(subtitle.ifBlank { version.folder.ifBlank { version.title } },
                    subtitle = version.folder.takeIf { subtitle.isNotBlank() && it.isNotBlank() },
                    chevron = false, onClick = { model.selectVersion(version); close() }) {
                    if (version.id == selected.id) Icon(Icons.Default.Check, "Selected", tint = LocalAccent.current)
                    GlassIconButton(Icons.Default.Delete, "Delete version", { deleting = version },
                        enabled = !model.offline && !busy)
                }
            }
        }
    }
    deleting?.let { version ->
        ConfirmationDialog("Delete this version?", version.version ?: version.folder.ifBlank { version.title },
            listOf(BookAction("Delete", destructive = true) {
                busy = true
                model.scope.launch {
                    try {
                        model.client.deleteLibraryItem(version.id)
                        model.replaceInCollections(version)
                        if (model.playback.current?.id == version.id) model.playback.stop(save = false)
                        if (model.playback.reading?.id == version.id) model.playback.reading = null
                        if (model.router.media?.item?.id == version.id) model.router.media = null
                        model.library = model.library.filterNot { it.id == version.id }
                        if (model.local(version.id) != null) model.removeDownload(version.id)
                        val choices = model.preferences.value<Map<String, String>>("versions").orEmpty()
                        if (choices[model.works.key(version)] == version.id)
                            model.preferences.put("versions", choices - model.works.key(version))
                        model.refreshLibrary()
                    } catch (e: CancellationException) { throw e }
                    catch (e: Exception) { model.report(e) }
                    finally { busy = false }
                }
            }), { deleting = null })
    }
}
