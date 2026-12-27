package me.febsho.aiobooks.shell

import me.febsho.aiobooks.design.LocalAccent
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.Role
import androidx.compose.foundation.background
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.ui.draw.clip
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.BasicText
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import me.febsho.aiobooks.core.*
import me.febsho.aiobooks.design.*
import me.febsho.aiobooks.kit.*

fun merge(insets: PaddingValues, horizontal: Int = 0) = PaddingValues(
    start = horizontal.dp, end = horizontal.dp,
    top = insets.calculateTopPadding() + 8.dp, bottom = insets.calculateBottomPadding() + 24.dp)

/** A scrolling page under the glass bars, over the living canvas. */
@Composable
fun Page(insets: PaddingValues, horizontal: Int = 16, maxWidth: Dp = FormWidth,
    state: androidx.compose.foundation.lazy.LazyListState = androidx.compose.foundation.lazy.rememberLazyListState(),
    overview: Boolean = false, content: LazyListScope.() -> Unit) {
    LivingCanvas(overview = overview) {
        LazyColumn(Modifier.align(Alignment.TopCenter).adaptiveWidth(maxWidth).fillMaxSize(), state = state, contentPadding = merge(insets, horizontal),
            verticalArrangement = Arrangement.spacedBy(16.dp), content = content)
    }
}

@Composable
fun Heading(text: String, modifier: Modifier = Modifier) =
    Text(text, modifier, style = Theme.shelfHeading)

@Composable
fun Secondary(text: String, modifier: Modifier = Modifier, lines: Int = Int.MAX_VALUE) =
    Text(text, modifier, color = Theme.secondary, style = Theme.caption, maxLines = lines,
        overflow = TextOverflow.Ellipsis)

@Composable
fun Chips(labels: List<String>, selected: Int, onSelect: (Int) -> Unit, modifier: Modifier = Modifier) {
    Row(modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        labels.forEachIndexed { i, label ->
            val on = i == selected
            GlassSurface(Modifier.heightIn(min = 48.dp).clip(CircleShape)
                .selectable(on, role = Role.Tab) { onSelect(i) }, refract = false,
                tint = if (on) LocalAccent.current.copy(alpha = .18f) else Color.Transparent) {
                Text(label, Modifier.padding(horizontal = 12.dp, vertical = 7.dp),
                    color = if (on) LocalAccent.current else Color.White, fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
            }
        }
    }
}

fun BookKind.singular() = when (this) {
    BookKind.audio -> "Audiobook"
    BookKind.comic -> "Comic"
    BookKind.manga -> "Manga"
    else -> "Book"
}

/** A common crop and caption baseline for rails and grids. */
@Composable
fun AppModel.Tile(title: String, author: String, cover: String, kind: BookKind, source: String,
                  modifier: Modifier = Modifier, progress: Double? = null, badge: String? = null,
                  versions: String? = null, onClick: (() -> Unit)? = null) {
    Column(modifier.then(if (onClick == null) Modifier else Modifier.clickable(onClick = onClick)),
        verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Box(Modifier.fillMaxWidth().aspectRatio(.70f)) {
            Cover(cover, title, author, kind, Modifier.matchParentSize(), source, ratio = .70f, pixelLimit = 520)
            if (progress != null && progress > 0) androidx.compose.material3.LinearProgressIndicator(
                progress = { progress.toFloat().coerceIn(0f, 1f) },
                modifier = Modifier.align(Alignment.BottomCenter).fillMaxWidth().padding(5.dp).height(3.dp))
            if (versions != null) VersionBadge(versions, Modifier.align(Alignment.TopStart).padding(5.dp))
        }
        Text(title, style = Theme.bookCaption, minLines = 2, maxLines = 2, overflow = TextOverflow.Ellipsis)
        Secondary(author.ifBlank { "Unknown author" }, lines = 1)
        badge?.let { Text(it, color = LocalAccent.current, style = Theme.caption, maxLines = 2, overflow = TextOverflow.Ellipsis) }
    }
}

@Composable
internal fun VersionBadge(label: String, modifier: Modifier = Modifier) {
    Text(label, modifier.clip(CircleShape).background(Color.Black.copy(alpha = .8f))
        .padding(horizontal = 6.dp, vertical = 3.dp), color = Color.White, style = Theme.caption,
        maxLines = 1, overflow = TextOverflow.Ellipsis)
}

fun BookKind.label() = when (this) {
    BookKind.audio -> "Audiobooks"
    BookKind.ebook -> "Books"
    BookKind.comic -> "Comics"
    BookKind.manga -> "Manga"
    else -> "Books"
}

fun duration(seconds: Double): String {
    val total = seconds.toLong().coerceAtLeast(0)
    val h = total / 3600
    val m = total % 3600 / 60
    return if (h > 0) "${h}h ${m}m" else "${m}m"
}

fun clock(seconds: Double): String {
    val t = seconds.toLong().coerceAtLeast(0)
    return if (t >= 3600) "%d:%02d:%02d".format(t / 3600, t % 3600 / 60, t % 60) else "%d:%02d".format(t / 60, t % 60)
}
