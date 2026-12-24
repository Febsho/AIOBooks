package me.febsho.aiobooks.feature.library

import me.febsho.aiobooks.feature.extras.TogetherLine
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectVerticalDragGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.delay
import me.febsho.aiobooks.core.AppModel
import me.febsho.aiobooks.design.*
import me.febsho.aiobooks.feature.reader.BookmarkSheet
import me.febsho.aiobooks.kit.Bookmark
import me.febsho.aiobooks.kit.LibraryItem
import me.febsho.aiobooks.shell.*

internal data class TimelineEntry(
    val label: String, val fraction: Float? = null, val current: Boolean = false,
    val detail: String? = null, val level: Int = 0, val choose: () -> Unit,
)

@Composable
internal fun MediaTimeline(
    model: AppModel, item: LibraryItem, title: String, position: Float,
    chapters: List<TimelineEntry>, bookmarkFraction: (Bookmark) -> Float?,
    newBookmark: () -> Bookmark, jump: (Bookmark) -> Unit, seek: (Float) -> Unit,
    modifier: Modifier = Modifier,
    pages: (@Composable (close: () -> Unit) -> Unit)? = null,
) {
    var expanded by remember { mutableStateOf(false) }
    var editing by remember { mutableStateOf(false) }
    var add by remember { mutableStateOf(false) }
    var section by remember { mutableIntStateOf(0) }
    var draft by remember { mutableStateOf<Float?>(null) }
    var note by remember { mutableStateOf<String?>(null) }
    val marks = model.account.bookmarks.bookmarks(item.id)
    fun bookmark(mark: Bookmark) {
        jump(mark)
        note = mark.text.ifBlank { mark.label }.ifBlank { "Bookmark" }
    }
    LaunchedEffect(note) { if (note != null) { delay(2700); note = null } }
    GlassSurface(modifier.widthIn(max = 620.dp).fillMaxWidth(), shape = androidx.compose.foundation.shape.RoundedCornerShape(24.dp)) {
        Column(Modifier.fillMaxWidth().padding(horizontal = 14.dp), horizontalAlignment = Alignment.CenterHorizontally) {
            note?.let { Text(it, Modifier.padding(top = 8.dp), style = Theme.caption, maxLines = 3) }
            TogetherLine(model, item.id)
            Row(Modifier.fillMaxWidth().height(36.dp).pointerInput(Unit) {
                var drag = 0f
                detectVerticalDragGestures(onDragStart = { drag = 0f }, onDragEnd = {
                    if (drag < -14.dp.toPx()) expanded = true
                }) { change, amount -> change.consume(); drag += amount }
            }.clickable(role = Role.Button, onClickLabel = "Expand timeline") { expanded = true },
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.Center) {
                Icon(Icons.Default.DragHandle, null, Modifier.size(19.dp))
                Text(title, Modifier.padding(start = 7.dp), maxLines = 1, style = Theme.caption)
            }
            BoxWithConstraints(Modifier.fillMaxWidth().height(54.dp)) {
                IOSSlider(draft ?: position.coerceIn(0f, 1f), { draft = it },
                    Modifier.align(Alignment.BottomCenter).fillMaxWidth().height(32.dp)
                        .semantics { contentDescription = "Timeline position" },
                    onFinished = { draft?.let(seek); draft = null })
                val ticks = chapters.filter { it.fraction != null }.distinctBy { (it.fraction!! * 30).toInt() }
                val accent = LocalAccent.current
                Canvas(Modifier.fillMaxSize()) {
                    ticks.forEach {
                        val x = 14.dp.toPx() + (size.width - 28.dp.toPx()) * it.fraction!!.coerceIn(0f, 1f)
                        drawLine(accent.copy(alpha = .77f), Offset(x, 28.dp.toPx()), Offset(x, 45.dp.toPx()), 1.5.dp.toPx())
                    }
                }
                val width = maxWidth
                ticks.forEach { entry ->
                    Box(Modifier.offset(x = (width - 32.dp) * entry.fraction!!.coerceIn(0f, 1f), y = 16.dp)
                        .size(32.dp, 23.dp).semantics { contentDescription = entry.label }
                        .clickable(role = Role.Button, onClick = entry.choose))
                }
                marks.mapNotNull { mark -> bookmarkFraction(mark)?.let { mark to it } }
                    .distinctBy { (_, at) -> (at * 24).toInt() }.forEach { (mark, at) ->
                        Box(Modifier.offset(x = (width - 30.dp) * at.coerceIn(0f, 1f), y = 13.dp).size(30.dp, 28.dp)
                            .clickable(role = Role.Button) { bookmark(mark) }, contentAlignment = Alignment.TopCenter) {
                            Icon(Icons.Default.Bookmark, mark.label.ifBlank { "Jump to bookmark" },
                                Modifier.size(17.dp), tint = accent)
                        }
                    }
            }
        }
    }
    if (expanded && !editing) BookSheet({ expanded = false }, medium = true) {
        val sections = if (pages == null) listOf("Chapters", "Bookmarks") else listOf("Chapters", "Bookmarks", "Pages")
        Row(Modifier.fillMaxWidth().padding(horizontal = 12.dp), verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(7.dp)) {
            SegmentedControl(sections, section, { section = it }, Modifier.weight(1f))
            GlassIconButton(Icons.Default.BookmarkAdd, "Add bookmark", {
                add = true
                editing = true
            })
        }
        when (section) {
            0 -> LazyColumn {
                if (chapters.isEmpty()) item { Secondary("No chapters found.", Modifier.padding(20.dp)) }
                items(chapters) { entry ->
                    FormRow(entry.label, modifier = Modifier.padding(start = (entry.level * 9).dp), subtitle = entry.detail, chevron = false,
                        onClick = { entry.choose(); expanded = false }) {
                        if (entry.current) Icon(Icons.Default.Check, "Current chapter", tint = LocalAccent.current)
                    }
                }
            }
            1 -> LazyColumn {
                item {
                    FormRow("Edit bookmark notes", icon = Icons.Default.Edit,
                        onClick = { add = false; editing = true })
                    if (marks.isEmpty()) Secondary("No bookmarks yet.", Modifier.padding(20.dp))
                }
                items(marks, key = { it.id }) { mark ->
                    FormRow(mark.label.ifBlank { "Bookmark" }, subtitle = mark.text.takeIf { it.isNotBlank() },
                        onClick = { bookmark(mark); expanded = false })
                }
            }
            else -> pages?.invoke { expanded = false }
        }
    }
    if (editing) {
        val bookmarkDraft = remember { newBookmark() }
        BookmarkSheet(model, item, bookmarkDraft, { bookmark(it); expanded = false }, startEditing = add) {
            editing = false
        }
    }
}
