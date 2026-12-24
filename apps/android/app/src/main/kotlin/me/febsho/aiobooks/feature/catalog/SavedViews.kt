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
    val action = if (goal > 0) "Edit yearly goal" else "Set yearly goal"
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
    if (editing) BookSheet({ editing = false }) {
        var value by remember { mutableIntStateOf(goal.takeIf { it > 0 } ?: 12) }
        Column(Modifier.padding(20.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Heading("Yearly goal")
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                GlassIconButton(Icons.Default.Remove, "One fewer book", { value-- }, enabled = value > 1)
                Text("$value ${if (value == 1) "book" else "books"}", Modifier.weight(1f))
                GlassIconButton(Icons.Default.Add, "One more book", { value++ }, enabled = value < 1000)
            }
            val presets = listOf(6, 12, 24, 52)
            Chips(presets.map(Int::toString), presets.indexOf(value), { value = presets[it] })
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                GlassButton({ model.saved.goal(value); editing = false }, prominent = true) { Text("Save") }
                if (goal > 0) GlassButton({ model.saved.goal(0); editing = false }) { Text("Remove goal") }
            }
        }
    }
}
