package me.febsho.aiobooks.feature.catalog

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Remove
import androidx.compose.ui.draw.clip
import androidx.compose.ui.semantics.Role
import me.febsho.aiobooks.shell.Chips
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Bookmark
import androidx.compose.material.icons.filled.BookmarkBorder
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import me.febsho.aiobooks.core.AppModel
import me.febsho.aiobooks.design.*
import me.febsho.aiobooks.kit.Book
import me.febsho.aiobooks.kit.BookKind
import me.febsho.aiobooks.kit.finishedCount
import me.febsho.aiobooks.shell.Heading

@Composable
internal fun WishlistButton(model: AppModel, book: Book, iconOnly: Boolean = false) {
    val state = model.saved.state ?: return
    val saved = state.wishlist.any { it.id == book.id }
    val label = if (saved) "Remove from Wishlist" else "Add to Wishlist"
    if (iconOnly) GlassIconButton(if (saved) Icons.Default.Bookmark else Icons.Default.BookmarkBorder,
        label, { model.saved.wish(book) })
    else GlassButton({ model.saved.wish(book) }) {
        Icon(if (saved) Icons.Default.Bookmark else Icons.Default.BookmarkBorder, null, Modifier.size(17.dp))
        Text(label)
    }
}

@Composable
internal fun WishlistShelf(model: AppModel, horizontal: Int = 16) {
    val books = model.saved.state?.wishlist.orEmpty()
    if (books.isNotEmpty()) model.BookShelf("Wishlist", books, "wishlist", horizontal)
}

@Composable
internal fun YearGoal(model: AppModel, showProgress: Boolean = false) {
    val goal = model.saved.state?.yearGoal ?: 0
    var listing by remember { mutableStateOf(false) }
    var editing by remember { mutableStateOf(false) }
    val count = model.saved.finishedThisYear
    val unit = if ((if (goal > 0) goal else count) == 1) "book" else "books"
    val action = if (goal > 0 || model.saved.state?.goals?.isNotEmpty() == true) "Edit goals" else "Set a goal"
    if (showProgress) {
        val shape = RoundedCornerShape(22.dp)
        GlassSurface(Modifier.fillMaxWidth().clip(shape).clickable(role = Role.Button) { listing = true }, shape) {
            Row(Modifier.fillMaxWidth().padding(16.dp), verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                Box(contentAlignment = Alignment.Center) {
                    CircularProgressIndicator(progress = { if (goal > 0) (count.toFloat() / goal).coerceIn(0f, 1f) else 0f },
                        modifier = Modifier.size(48.dp), color = LocalAccent.current)
                    Text(count.toString(), style = Theme.bookCaption)
                }
                Column {
                    Text(if (goal > 0) "$count of $goal $unit this year" else "$count $unit this year",
                        style = Theme.bookCaption)
                    goalKinds.forEach { (kind, name) ->
                        val own = model.saved.state?.goals?.get(kind.rawValue) ?: 0
                        if (own > 0) Text("$name · ${finishedOf(model, kind)} of ${amount(model, own, kind)}",
                            color = Theme.secondary, style = Theme.caption)
                    }
                    Text("View finished titles", color = LocalAccent.current)
                }
            }
        }
    } else GlassButton({ editing = true }) { Text(action) }
    if (listing && !editing) BookSheet({ listing = false }) {
        Row(Modifier.fillMaxWidth().padding(16.dp), verticalAlignment = Alignment.CenterVertically) {
            Heading("Finished this year", Modifier.weight(1f))
            GlassButton({ editing = true }, enabled = !model.offline) { Text(action) }
        }
        LazyColumn {
            if (model.saved.yearlyFinishes.isEmpty()) item { me.febsho.aiobooks.shell.Secondary("No finished titles this year.", Modifier.padding(16.dp)) }
            items(model.saved.yearlyFinishes, key = { it.key }) { entry ->
                FormRow(entry.title, subtitle = entry.author, chevron = false) {
                    GlassIconButton(Icons.Default.Remove, "Remove ${entry.title} from finished", { model.saved.unfinish(entry) })
                }
            }
        }
    }
    if (editing) BookSheet({ editing = false }) { GoalEditor(model) { editing = false } }
}

private val goalKinds = listOf(BookKind.ebook to "Books", BookKind.audio to "Audiobooks",
    BookKind.comic to "Comics", BookKind.manga to "Manga")

private fun countsChapters(model: AppModel, kind: BookKind?) =
    kind == BookKind.manga && model.saved.state?.mangaUnit != "series"

private fun amount(model: AppModel, value: Int, kind: BookKind?): String {
    val unit = if (kind != BookKind.manga) "book" else if (countsChapters(model, kind)) "chapter" else "series"
    return "$value $unit" + if (value == 1 || unit == "series") "" else "s"
}

private fun finishedOf(model: AppModel, kind: BookKind) = model.saved.state?.finishedCount(
    java.time.Year.now().value, kind, model.library.filterNot(model.saved::isFinished)) ?: 0

@Composable
private fun GoalEditor(model: AppModel, close: () -> Unit) {
    var picked by remember { mutableIntStateOf(0) } // 0 is everything together
    val kind = goalKinds.getOrNull(picked - 1)?.first
    val chapters = countsChapters(model, kind)
    val stored = if (kind == null) model.saved.state?.yearGoal ?: 0 else model.saved.state?.goals?.get(kind.rawValue) ?: 0
    var value by remember(kind, chapters, stored) { mutableIntStateOf(stored.takeIf { it > 0 } ?: if (chapters) 250 else 12) }
    val step = if (chapters) 10 else 1
    val most = if (chapters) 20000 else 1000
    Column(Modifier.padding(20.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Heading("Yearly goal")
        Chips(listOf("Everything") + goalKinds.map { it.second }, picked, { picked = it })
        if (kind == BookKind.manga) Chips(listOf("Count chapters", "Count whole series"), if (chapters) 0 else 1,
            { model.saved.mangaUnit(if (it == 0) "chapter" else "series") })
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            GlassIconButton(Icons.Default.Remove, "Lower the goal", { value = maxOf(1, value - step) }, enabled = value > 1)
            Text(amount(model, value, kind), Modifier.weight(1f))
            GlassIconButton(Icons.Default.Add, "Raise the goal", { value = minOf(most, value + step) }, enabled = value < most)
        }
        val presets = if (chapters) listOf(100, 250, 500, 1000) else listOf(6, 12, 24, 52)
        Chips(presets.map(Int::toString), presets.indexOf(value), { value = presets[it] })
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            GlassButton({ model.saved.goal(value, kind?.rawValue); close() }, prominent = true) { Text("Save") }
            if (stored > 0) GlassButton({ model.saved.goal(0, kind?.rawValue); close() }) { Text("Remove goal") }
        }
    }
}
