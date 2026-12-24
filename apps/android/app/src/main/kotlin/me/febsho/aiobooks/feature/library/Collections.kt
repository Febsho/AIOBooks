package me.febsho.aiobooks.feature.library

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import kotlinx.serialization.json.JsonNull
import me.febsho.aiobooks.core.*
import me.febsho.aiobooks.design.*
import me.febsho.aiobooks.feature.settings.Field
import me.febsho.aiobooks.kit.*
import me.febsho.aiobooks.shell.*

@Composable
internal fun CollectionsShelf(model: AppModel, modifier: Modifier = Modifier) {
    val collections = model.preferences.collections
    var creating by remember { mutableStateOf(false) }
    Column(modifier, verticalArrangement = Arrangement.spacedBy(9.dp)) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = androidx.compose.ui.Alignment.CenterVertically) {
            Heading("Collections", Modifier.weight(1f))
            GlassIconButton(Icons.Default.Add, "New collection", { creating = true })
        }
        if (collections.isEmpty()) Secondary("Create a collection to organize your titles.")
        else LazyRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            items(collections, key = { it.first }) { (key, collection) ->
                GlassButton({ model.router.push(Route.Page(collection.name) { insets -> CollectionPage(model, key, insets) }) }) {
                    Text(collection.name, maxLines = 1)
                    Text(collection.items.size.toString(), color = Theme.secondary)
                }
            }
        }
    }
    if (creating) CollectionName("New collection", "", { creating = false }) {
        model.preferences.createCollection(it)
        creating = false
    }
}

@Composable
internal fun CollectionPicker(model: AppModel, item: LibraryItem, close: () -> Unit) {
    var creating by remember { mutableStateOf(false) }
    if (creating) CollectionName("New collection", "", { creating = false }) {
        model.preferences.createCollection(it, item.id)
        creating = false
    } else BookSheet(close, medium = true) {
        Column(Modifier.fillMaxWidth().padding(16.dp)) { Heading("Add to collection") }
        LazyColumn {
            items(model.preferences.collections, key = { it.first }) { (key, value) ->
                FormRow(value.name, chevron = false) {
                    IOSSwitch(item.id in value.items, { model.preferences.toggleCollection(key, item.id) })
                }
            }
            item { FormRow("New collection", icon = Icons.Default.Add, onClick = { creating = true }) }
        }
    }
}

@Composable
private fun CollectionName(title: String, initial: String, dismiss: () -> Unit, save: (String) -> Unit) {
    var name by remember { mutableStateOf(initial) }
    BookSheet(dismiss, medium = true) {
        Column(Modifier.fillMaxWidth().padding(20.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Heading(title)
            Field("Name", name) { name = it.take(100) }
            GlassButton({ save(name.trim()) }, prominent = true, enabled = name.isNotBlank()) { Text("Save") }
        }
    }
}

@Composable
private fun CollectionPage(model: AppModel, key: String, insets: PaddingValues) {
    val collection = model.preferences.value<UserCollection>(key)
    var rename by remember { mutableStateOf(false) }
    var delete by remember { mutableStateOf(false) }
    Page(insets) {
        if (collection == null) item { EmptyView("Collection unavailable", Icons.Default.Folder) }
        else {
            item {
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    GlassButton({ rename = true }) { Text("Rename") }
                    GlassButton({ delete = true }) { Text("Delete collection") }
                }
            }
            val books = collection.items.mapNotNull { id -> model.library.find { it.id == id } }
            if (books.isEmpty()) item { EmptyView("No titles in this collection", Icons.Default.LibraryBooks) }
            items(books, key = { it.id }) { title ->
                val source = "$key/${title.id}"
                FormRow(title.title, subtitle = title.author, onClick = { model.open(title, source) }, chevron = false) {
                    Row(verticalAlignment = androidx.compose.ui.Alignment.CenterVertically) {
                        model.Cover(title.cover, title.title, title.author, title.kind, Modifier.width(32.dp), source, ratio = .7f)
                        GlassMenuButton(Icons.Default.MoreHoriz, "Actions for ${title.title}", listOf(
                            BookAction("Move up", enabled = collection.items.firstOrNull() != title.id) { model.preferences.moveCollectionItem(key, title.id, -1) },
                            BookAction("Move down", enabled = collection.items.lastOrNull() != title.id) { model.preferences.moveCollectionItem(key, title.id, 1) },
                            BookAction("Remove from collection", destructive = true) { model.preferences.toggleCollection(key, title.id) },
                        ))
                    }
                }
            }
        }
    }
    if (rename && collection != null) CollectionName("Rename collection", collection.name, { rename = false }) {
        model.preferences.put(key, collection.copy(name = it))
        rename = false
    }
    if (delete && collection != null) ConfirmationDialog("Delete collection?", collection.name,
        listOf(BookAction("Delete", destructive = true) {
            model.preferences.change(key, JsonNull)
            model.router.pop()
        }), { delete = false })
}
