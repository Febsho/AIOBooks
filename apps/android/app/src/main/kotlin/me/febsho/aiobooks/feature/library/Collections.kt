package me.febsho.aiobooks.feature.library

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.grid.*
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import kotlinx.serialization.json.JsonNull
import me.febsho.aiobooks.core.*
import me.febsho.aiobooks.design.*
import me.febsho.aiobooks.feature.catalog.MenuPicker
import me.febsho.aiobooks.feature.settings.Field
import me.febsho.aiobooks.kit.*
import me.febsho.aiobooks.shell.*

private data class Preset(val name: String, val icon: String, val rule: SmartRule)
private fun preset(name: String, icon: String, vararg conditions: Pair<String, String>) =
    Preset(name, icon, SmartRule("any", conditions.map { (field, value) -> SmartCondition(field, value) }))

private val presets = listOf(
    preset("Marvel", "bolt", "text" to "marvel, spider-man, x-men, avengers, iron man, deadpool, wolverine, daredevil, fantastic four, hulk, thor, captain america, venom"),
    preset("DC", "shield", "text" to "dc comics, batman, superman, wonder woman, justice league, joker, harley quinn, nightwing, green lantern, the flash, sandman"),
    preset("Star Wars", "rocket", "text" to "star wars, darth vader, mandalorian, jedi"),
    preset("Image & indie", "spark", "publisher" to "image comics, dark horse, boom, idw, oni press"),
    preset("Shonen", "bolt", "genre" to "shounen, shonen",
        "text" to "naruto, one piece, bleach, dragon ball, jujutsu, my hero academia, boruto, demon slayer, hunter x hunter, black clover"),
    preset("Dark & seinen", "moon", "genre" to "seinen, psychological, horror",
        "text" to "berserk, tokyo ghoul, monster, vagabond, vinland, chainsaw man"),
    preset("Comics & manga", "books", "kind" to "comic,manga"),
    preset("Crime & thriller", "search", "genre" to "thriller, crime, mystery, detective"),
    preset("Fantasy worlds", "spark", "genre" to "fantasy, magic, litrpg"),
    preset("Space & sci-fi", "rocket", "genre" to "science fiction, sci-fi, space, dystopia"),
    preset("Horror nights", "moon", "genre" to "horror, ghost, supernatural"),
    preset("Love stories", "heart", "genre" to "romance, love"),
    preset("True stories", "person", "genre" to "biography, history, memoir, true crime"),
    preset("Fresh in", "new", "addedDays" to "30"),
    preset("Almost forgotten", "time", "idleDays" to "30"),
    preset("Not started", "books", "status" to "new"),
    preset("Finished", "check", "status" to "finished"),
)

private val fieldLabels = listOf("text" to "Any text", "title" to "Title", "author" to "Author", "series" to "Series",
    "genre" to "Genre", "publisher" to "Publisher", "kind" to "Format", "language" to "Language",
    "status" to "Status", "addedDays" to "Added within days", "idleDays" to "Days since opened", "versions" to "Version count")

private fun collectionIcon(icon: String?) = when (icon) {
    "bolt" -> Icons.Default.Bolt
    "shield" -> Icons.Default.Shield
    "rocket" -> Icons.Default.RocketLaunch
    "spark" -> Icons.Default.AutoAwesome
    "moon" -> Icons.Default.Bedtime
    "search" -> Icons.Default.Search
    "heart" -> Icons.Default.Favorite
    "person" -> Icons.Default.Person
    "time" -> Icons.Default.Schedule
    "new" -> Icons.Default.NewReleases
    "check" -> Icons.Default.CheckCircle
    else -> Icons.Default.CollectionsBookmark
}

private fun AppModel.openCollection(key: String, collection: UserCollection) =
    router.push(Route.Page(collection.name) { CollectionPage(this, key, it) })

@Composable
internal fun CollectionsShelf(model: AppModel, modifier: Modifier = Modifier) {
    val collections = model.preferences.collections
    var creating by remember { mutableStateOf(false) }
    Column(modifier, verticalArrangement = Arrangement.spacedBy(9.dp)) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            if (collections.isNotEmpty()) Box(Modifier.weight(1f)) {
                ShelfHeading("Collections", {
                    model.router.push(Route.Page("Collections") { CollectionsPage(model, it) })
                })
            } else Spacer(Modifier.weight(1f))
            if (collections.isNotEmpty()) GlassIconButton(Icons.Default.Add, "New collection", { creating = true })
            else GlassButton({ creating = true }) { Icon(Icons.Default.Add, null); Text("New collection") }
        }
        if (collections.isNotEmpty()) LazyRow(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            items(collections, key = { it.first }) { (key, collection) ->
                CollectionCard(model, collection, model.collectionBooks(collection), Modifier.width(LocalBookWindow.current.coverSize(150.dp))) {
                    model.openCollection(key, collection)
                }
            }
        }
    }
    if (creating) NewCollection(model, close = { creating = false })
}

@Composable
private fun CollectionCard(model: AppModel, collection: UserCollection, books: List<LibraryItem>, modifier: Modifier,
                           onClick: () -> Unit) {
    val shape = RoundedCornerShape(16.dp)
    Column(modifier.clip(shape).background(Color.White.copy(alpha = .07f)).clickable(onClick = onClick).padding(10.dp),
        verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Box(Modifier.fillMaxWidth().height(100.dp), contentAlignment = Alignment.Center) {
            if (books.isEmpty()) Icon(collectionIcon(collection.icon), null, Modifier.size(38.dp), tint = LocalAccent.current)
            else books.take(4).withIndex().reversed().forEach { (index, item) ->
                val offset = when (index) { 0 -> 0; 1 -> -21; 2 -> 21; else -> 38 }
                model.Cover(item.cover, item.title, item.author, item.kind,
                    Modifier.offset(x = offset.dp).rotate(offset / 2.5f).width(55.dp), ratio = .70f, pixelLimit = 200)
            }
        }
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(collection.name, Modifier.weight(1f), style = Theme.bookCaption, minLines = 2, maxLines = 2,
                overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis)
            if (collection.rule != null) Icon(Icons.Default.AutoAwesome, "Automatic collection",
                Modifier.size(16.dp), tint = LocalAccent.current)
        }
        Secondary("${books.size} ${if (books.size == 1) "title" else "titles"}")
    }
}

@Composable
private fun CollectionsPage(model: AppModel, insets: PaddingValues) {
    var query by rememberSaveable { mutableStateOf("") }
    var kind by rememberSaveable { mutableIntStateOf(0) }
    var status by rememberSaveable { mutableIntStateOf(0) }
    var sort by rememberSaveable { mutableIntStateOf(0) }
    var creating by remember { mutableStateOf(false) }
    val formats = listOf(BookKind.audio, BookKind.ebook, BookKind.comic, BookKind.manga)
    val rows = model.preferences.collections.map { (key, collection) -> Triple(key, collection, model.collectionBooks(collection)) }
        .filter { (_, collection, books) ->
            searchText(query) in searchText(collection.name) && ((kind == 0 && status == 0) || books.any {
                (kind == 0 || it.kind == formats[kind - 1]) &&
                    (status == 0 || model.workStatus(it) == WorkStatus.entries[status - 1])
            })
        }.let { matching ->
            when (sort) {
                1 -> matching.sortedBy { searchText(it.second.name) }
                2 -> matching.sortedByDescending { it.second.created }
                else -> matching
            }
        }
    LivingCanvas {
        LazyVerticalGrid(GridCells.Adaptive(140.dp),
            Modifier.align(Alignment.TopCenter).adaptiveWidth(GalleryWidth).fillMaxSize(), contentPadding = merge(insets, 16),
            horizontalArrangement = Arrangement.spacedBy(12.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            item(span = { GridItemSpan(maxLineSpan) }) {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        Box(Modifier.weight(1f)) { SearchField(query, { query = it }, "Find a collection") }
                        GlassMenuButton(Icons.Default.SwapVert, "Sort collections",
                            listOf("Default", "Title", "Newest").mapIndexed { index, label ->
                                BookAction(label, checked = sort == index) { sort = index }
                            })
                    }
                    Chips(listOf("All formats") + formats.map { it.filterLabel() }, kind, { kind = it })
                    Chips(listOf("All statuses", "New", "Started", "Finished"), status, { status = it })
                    GlassButton({ creating = true }) { Text("New collection") }
                }
            }
            items(rows, key = { it.first }) { (key, collection, books) ->
                CollectionCard(model, collection, books, Modifier.fillMaxWidth()) { model.openCollection(key, collection) }
            }
            if (rows.isEmpty()) item(span = { GridItemSpan(maxLineSpan) }) {
                EmptyView("No matching collections", Icons.Default.CollectionsBookmark)
            }
        }
    }
    if (creating) NewCollection(model, close = { creating = false })
}

@Composable
internal fun CollectionPicker(model: AppModel, item: LibraryItem, close: () -> Unit) {
    var creating by remember { mutableStateOf(false) }
    if (creating) NewCollection(model, item, close = { creating = false })
    else BookSheet(close, medium = true) {
        Column(Modifier.fillMaxWidth().padding(16.dp)) { Heading("Add to collection") }
        LazyColumn {
            items(model.preferences.collections, key = { it.first }) { (key, value) ->
                val ids = model.works.versions(item).map { it.id }.toSet() + item.id
                val manual = value.items.any { it in ids }
                FormRow(value.name, subtitle = "Automatic collection".takeIf { value.rule != null }, chevron = false) {
                    IOSSwitch(manual, {
                        model.preferences.updateCollection(key, value.copy(
                            items = if (manual) value.items.filterNot { it in ids } else value.items + item.id))
                    })
                }
            }
            item { FormRow("New collection", icon = Icons.Default.Add, onClick = { creating = true }) }
        }
    }
}

@Composable
private fun NewCollection(model: AppModel, item: LibraryItem? = null, existing: Pair<String, UserCollection>? = null,
                          close: () -> Unit) {
    var editing by remember { mutableStateOf("Edit rule".takeIf { existing != null }) }
    fun save(name: String, icon: String? = null, rule: SmartRule? = null) {
        if (existing == null) model.preferences.createCollection(name, item?.id, icon, rule)
        // The collection may have changed on another device while the editor was open.
        else model.preferences.value<UserCollection>(existing.first)?.let {
            model.preferences.updateCollection(existing.first, it.copy(name = name.trim(), rule = rule))
        }
        close()
    }
    val mode = editing
    if (mode != null) BookSheet({ if (existing != null) close() else editing = null }) {
        var name by remember { mutableStateOf(existing?.second?.name.orEmpty()) }
        var match by remember { mutableStateOf(existing?.second?.rule?.match ?: "any") }
        var conditions by remember { mutableStateOf(existing?.second?.rule?.conditions?.ifEmpty { null } ?: listOf(SmartCondition())) }
        val automatic = mode != "Empty collection"
        val rule = SmartRule(match, conditions)
        val preview = if (automatic) model.collectionBooks(UserCollection(name, rule = rule)) else emptyList()
        LazyColumn(Modifier.fillMaxWidth(), contentPadding = PaddingValues(20.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)) {
            item {
                Heading(mode)
                Field("Name", name) { name = it.take(100) }
            }
            if (automatic) {
                item { Chips(listOf("Match any", "Match all"), if (match == "any") 0 else 1, { match = if (it == 0) "any" else "all" }) }
                items(conditions.size) { index ->
                    val condition = conditions[index]
                    fun change(next: SmartCondition) { conditions = conditions.mapIndexed { i, row -> if (i == index) next else row } }
                    Column(verticalArrangement = Arrangement.spacedBy(5.dp)) {
                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            Box(Modifier.weight(1f)) {
                                MenuPicker("Field", condition.field, fieldLabels) { change(condition.copy(field = it, value = "")) }
                            }
                            GlassIconButton(Icons.Default.RemoveCircleOutline, "Remove condition",
                                { conditions = conditions.filterIndexed { i, _ -> i != index } }, enabled = conditions.size > 1)
                        }
                        val hint = when (condition.field) {
                            "kind" -> "audio, ebook, comic, manga"
                            "language" -> "Language code, e.g. en"
                            "status" -> "new, started, finished"
                            "addedDays", "idleDays" -> "Number of days"
                            "versions" -> "Minimum versions"
                            else -> "Comma-separated words"
                        }
                        Field(hint, condition.value) { change(condition.copy(value = it.take(400))) }
                    }
                }
                item {
                    GlassButton({ conditions = conditions + SmartCondition() }, enabled = conditions.size < 30) {
                        Icon(Icons.Default.Add, null)
                        Text("Add condition")
                    }
                }
                item {
                    Heading("Preview · ${preview.size} ${if (preview.size == 1) "title" else "titles"}")
                    LazyRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        items(preview.take(16), key = { it.id }) { book ->
                            model.Cover(book.cover, book.title, book.author, book.kind, Modifier.width(54.dp), ratio = .70f, pixelLimit = 180)
                        }
                    }
                }
            }
            item {
                GlassButton({ save(name, "spark".takeIf { automatic }, rule.takeIf { automatic }) },
                    prominent = true, enabled = name.isNotBlank() && (!automatic || conditions.all { it.value.isNotBlank() })) {
                    Text(if (existing == null) "Create collection" else "Save")
                }
            }
        }
    } else BookSheet(close) {
        LazyColumn(Modifier.fillMaxWidth(), contentPadding = PaddingValues(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            item { Heading("New collection") }
            item { FormRow("Empty collection", icon = Icons.Default.Add, onClick = { editing = "Empty collection" }) }
            item { Heading("Automatic collections") }
            items(presets.chunked(2)) { pair ->
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    pair.forEach { preset ->
                        val collection = UserCollection(preset.name, icon = preset.icon, rule = preset.rule)
                        CollectionCard(model, collection, model.collectionBooks(collection), Modifier.weight(1f)) {
                            save(preset.name, preset.icon, preset.rule)
                        }
                    }
                    if (pair.size == 1) Spacer(Modifier.weight(1f))
                }
            }
            item { FormRow("Custom rule", icon = Icons.Default.Tune, onClick = { editing = "Custom rule" }) }
        }
    }
}

@Composable
private fun CollectionPage(model: AppModel, key: String, insets: PaddingValues) {
    val collection = model.preferences.value<UserCollection>(key)
    var edit by remember { mutableStateOf(false) }
    var rename by remember { mutableStateOf(false) }
    var delete by remember { mutableStateOf(false) }
    if (collection == null) {
        Page(insets) { item { EmptyView("Collection unavailable", Icons.Default.Folder) } }
        return
    }
    ShelfGrid(model, model.collectionBooks(collection).map(::libraryRow), insets, key, libraryBacked = true,
        header = {
            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                if (collection.rule != null) GlassButton({ edit = true }) { Text("Edit rule") }
                GlassButton({ rename = true }) { Text("Rename") }
                GlassButton({ delete = true }) { Text("Delete collection") }
            }
        }, actions = { item ->
            val ids = model.works.versions(item).map { it.id }.toSet()
            val manualID = collection.items.firstOrNull { it in ids }
            if (manualID == null) emptyList() else listOf(
                BookAction("Move up", enabled = collection.items.firstOrNull() != manualID) { model.preferences.moveCollectionItem(key, manualID, -1) },
                BookAction("Move down", enabled = collection.items.lastOrNull() != manualID) { model.preferences.moveCollectionItem(key, manualID, 1) },
                BookAction("Remove manual addition", destructive = true) {
                    model.preferences.updateCollection(key, collection.copy(items = collection.items.filterNot { it in ids }))
                },
            )
        })
    if (edit) NewCollection(model, existing = key to collection) { edit = false }
    if (rename) BookSheet({ rename = false }, medium = true) {
        var name by remember { mutableStateOf(collection.name) }
        Column(Modifier.fillMaxWidth().padding(20.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Heading("Rename collection")
            Field("Name", name) { name = it.take(100) }
            GlassButton({
                model.preferences.updateCollection(key, collection.copy(name = name.trim()))
                rename = false
            }, prominent = true, enabled = name.isNotBlank()) { Text("Save") }
        }
    }
    if (delete) ConfirmationDialog("Delete collection?", collection.name,
        listOf(BookAction("Delete", destructive = true) {
            model.preferences.change(key, JsonNull)
            model.router.pop()
        }), { delete = false })
}
