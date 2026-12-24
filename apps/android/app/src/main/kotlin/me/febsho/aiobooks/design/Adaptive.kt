package me.febsho.aiobooks.design

import androidx.compose.foundation.layout.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp

@Immutable
internal data class BookWindow(val width: Dp, val height: Dp) {
    val wide = width >= 600.dp
    val expanded = width >= 840.dp
    val landscape = width > height
    val sidebarWidth = if (expanded) 168.dp else if (wide) 80.dp else 0.dp

    fun coverSize(compact: Dp): Dp = compact * when {
        expanded -> 1.15f
        wide -> 1.06f
        else -> 1f
    }
}

internal val LocalBookWindow = compositionLocalOf { BookWindow(0.dp, 0.dp) }
internal val ReadingWidth = 640.dp
internal val FormWidth = 680.dp
internal val DetailWidth = 960.dp
internal val GalleryWidth = 1280.dp

@Composable
internal fun Modifier.adaptiveWidth(max: Dp): Modifier =
    if (LocalBookWindow.current.wide) widthIn(max = max) else this

/** Put the cover beside the details when the pane has space for both. */
@Composable
internal fun DetailColumns(modifier: Modifier = Modifier, spacing: Dp,
    cover: @Composable (Modifier) -> Unit, details: @Composable ColumnScope.() -> Unit) {
    BoxWithConstraints(modifier.fillMaxWidth()) {
        if (LocalBookWindow.current.wide && maxWidth >= 480.dp) {
            val coverWidth = minOf(248.dp, maxWidth * .32f)
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(24.dp)) {
                cover(Modifier.width(coverWidth))
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(spacing), content = details)
            }
        } else {
            Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(spacing)) {
                cover(Modifier.align(Alignment.CenterHorizontally))
                details()
            }
        }
    }
}
