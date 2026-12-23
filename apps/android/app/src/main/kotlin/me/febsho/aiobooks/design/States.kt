package me.febsho.aiobooks.design

import androidx.compose.animation.core.*
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.layout.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.*
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.rotate
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import java.util.Locale

@Composable
fun RatingView(average: Double?, count: Int = 0, provider: String = "", modifier: Modifier = Modifier) {
    if (average == null) Text("No rating available", modifier, color = Theme.secondary, style = Theme.caption)
    else Row(modifier.semantics(mergeDescendants = true) {}, Arrangement.spacedBy(4.dp), Alignment.CenterVertically) {
        Icon(Icons.Default.Star, null, Modifier.size(13.dp))
        Text(String.format(Locale.US, "%.1f / 5 · %d · %s", average, count, provider), style = Theme.caption)
    }
}

@Composable
fun LoadingView(message: String = "Loading …", modifier: Modifier = Modifier) {
    val visible = remember { mutableStateOf(false) }
    Column(modifier.fillMaxSize().visibility(visible).semantics(mergeDescendants = true) {
        progressBarRangeInfo = ProgressBarRangeInfo.Indeterminate
    }, Arrangement.spacedBy(8.dp, Alignment.CenterVertically), Alignment.CenterHorizontally) {
        val step = if (!still && visible.value) rememberInfiniteTransition(label = "Loading")
            .animateFloat(0f, 8f, infiniteRepeatable(tween(800, easing = LinearEasing)), label = "Spinner") else null
        Canvas(Modifier.size(20.dp)) {
            val phase = step?.value?.toInt() ?: 0
            repeat(8) { i ->
                rotate((phase + i) * 45f) {
                    drawLine(Color.White.copy(alpha = .16f + .1f * i), Offset(center.x, size.height * .07f),
                        Offset(center.x, size.height * .24f), size.width * .11f, StrokeCap.Round)
                }
            }
        }
        Text(message, color = Theme.secondary, style = MaterialTheme.typography.bodyMedium)
    }
}

@Composable
fun EmptyView(title: String, icon: ImageVector, modifier: Modifier = Modifier, message: String? = null,
    actions: @Composable ColumnScope.() -> Unit = {}) {
    Column(modifier.fillMaxSize().padding(24.dp), Arrangement.spacedBy(10.dp, Alignment.CenterVertically),
        Alignment.CenterHorizontally) {
        Icon(icon, null, Modifier.size(52.dp), tint = Theme.secondary)
        Text(title, Modifier.semantics { heading() }, textAlign = TextAlign.Center, style = Theme.shelfHeading)
        if (message != null) Text(message, textAlign = TextAlign.Center, color = Theme.secondary)
        actions()
    }
}

@Composable
fun ErrorView(message: String, modifier: Modifier = Modifier, retry: () -> Unit) {
    EmptyView("Something went wrong", Icons.Default.Warning, modifier, message) {
        GlassButton(retry) { Text("Retry") }
    }
}

@Composable
fun ShelfLoading() {
    Row(Modifier.fillMaxWidth().padding(16.dp).semantics {
        contentDescription = "Loading titles"
        progressBarRangeInfo = ProgressBarRangeInfo.Indeterminate
    }, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        repeat(3) {
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Spacer(Modifier.fillMaxWidth().aspectRatio(.8f)
                    .background(Color.White.copy(alpha = .09f), RoundedCornerShape(12.dp)))
                Spacer(Modifier.fillMaxWidth(.7f).height(8.dp)
                    .background(Color.White.copy(alpha = .09f), RoundedCornerShape(4.dp)))
            }
        }
    }
}
