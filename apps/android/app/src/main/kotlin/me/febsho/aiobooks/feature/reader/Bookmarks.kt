package me.febsho.aiobooks.feature.reader

import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback
import me.febsho.aiobooks.feature.extras.QuotesSheet
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.Text
import androidx.compose.material3.TextField
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import me.febsho.aiobooks.core.AppModel
import me.febsho.aiobooks.design.*
import me.febsho.aiobooks.feature.settings.FieldShape
import me.febsho.aiobooks.feature.settings.fieldColors
import me.febsho.aiobooks.kit.*
import me.febsho.aiobooks.shell.*
import java.text.DateFormat
import java.util.Date

/** Several bookmarks for each title, each with its own note. */
@Composable
fun BookmarkSheet(model: AppModel, item: LibraryItem, draft: Bookmark, jump: (Bookmark) -> Unit,
                  allowAdd: Boolean = true, startEditing: Boolean = false, onDismiss: () -> Unit) {
    var editing by remember { mutableStateOf(draft.takeIf { startEditing && allowAdd }) }
    var quoting by remember { mutableStateOf(false) }
    val haptics = LocalHapticFeedback.current
    if (quoting) QuotesSheet(model, draft.copy(title = item.title, author = item.author)) { quoting = false }
    val bookmarks = model.account.bookmarks.bookmarks(item.id)
    val dates = remember { DateFormat.getDateInstance(DateFormat.MEDIUM) }
    BookSheet(onDismiss) {
        Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Box(Modifier.padding(horizontal = 20.dp, vertical = 8.dp)) { Heading("Bookmarks") }
            val current = editing
            if (current != null) {
                var text by remember(current.id) { mutableStateOf(current.text) }
                FormSection(header = current.label) {
                    Column(Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                        TextField(text, { text = it.take(BookmarkShelf.NOTE_LIMIT) }, Modifier.fillMaxWidth(),
                            label = { Text("Add a note (optional)") }, minLines = 3, maxLines = 10,
                            shape = FieldShape, colors = fieldColors())
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            GlassButton({ editing = null }) { Text("Cancel") }
                            GlassButton({
                                val note = text.trim()
                                model.account.change {
                                    if (current.created == 0L) it.add(current.copy(text = note)) else it.edit(current.id, note)
                                }
                                haptics.performHapticFeedback(HapticFeedbackType.LongPress)
                                editing = null
                            }, prominent = true) { Text("Save") }
                        }
                    }
                }
            } else if (allowAdd) FormSection {
                FormRow(if (item.kind == BookKind.audio) "Add bookmark at this time" else "Add bookmark on this page", icon = Icons.Default.BookmarkAdd, chevron = false, divider = false,
                    onClick = { editing = draft })
                FormRow("Quotes", icon = Icons.Default.FormatQuote, divider = false, onClick = { quoting = true })
            }
            if (bookmarks.isEmpty()) Box(Modifier.padding(horizontal = 32.dp, vertical = 8.dp)) {
                Secondary(if (allowAdd) "No bookmarks yet. Add a bookmark with a note to sync it across your devices."
                    else "No bookmarks yet. Open the title to add one.")
            } else FormSection(footer = "Swipe a bookmark to edit or delete it.") {
                bookmarks.forEach { mark ->
                    key(mark.id) {
                        SwipeActions(listOf(
                            BookAction("Delete", destructive = true) { model.account.change { it.remove(mark.id) } },
                            BookAction("Edit note") { editing = mark })) {
                            val place = if (item.files.size > 1) item.files.getOrNull(mark.file)?.name?.substringBeforeLast('.') else null
                            FormRow(mark.label.ifEmpty { "Page ${mark.page + 1}" }, icon = Icons.Default.Bookmark, chevron = false,
                                subtitle = listOfNotNull(mark.quote.ifEmpty { null }?.let { "“$it”" }, mark.text.ifEmpty { null }, place, dates.format(Date(mark.created))).joinToString("\n"),
                                onClick = { onDismiss(); jump(mark) })
                        }
                    }
                }
            }
        }
    }
}
