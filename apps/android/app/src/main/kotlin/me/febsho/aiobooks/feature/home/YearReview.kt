package me.febsho.aiobooks.feature.home

import android.graphics.Bitmap
import android.graphics.Canvas as AndroidCanvas
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.Typeface
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Share
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material.icons.filled.Close
import androidx.compose.ui.Alignment
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import kotlinx.coroutines.*
import me.febsho.aiobooks.core.AppModel
import me.febsho.aiobooks.design.*
import me.febsho.aiobooks.feature.reader.shareImage
import me.febsho.aiobooks.feature.reader.shareImageUri
import me.febsho.aiobooks.kit.YearReview
import me.febsho.aiobooks.kit.yearReview
import me.febsho.aiobooks.shell.*
import java.time.Year
import java.util.Locale

@Composable
internal fun YearReviewSheet(model: AppModel, close: () -> Unit) {
    val year = Year.now().value
    val history = model.activity
    val review = remember(year, history.days, model.library, model.saved.finishedThisYear) {
        yearReview(year, history, model.library, model.saved.finishedThisYear)
    }
    val accent = LocalAccent.current
    val scope = rememberCoroutineScope()
    val context = LocalContext.current
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    fun send(card: String?) {
        busy = true
        scope.launch {
            try {
                val uri = withContext(Dispatchers.IO) {
                    shareImageUri(context, reviewImage(review, accent.toArgb(), card), "YearReview")
                }
                shareImage(context, uri, card ?: "${review.year} in review")
            } catch (e: CancellationException) { throw e }
            catch (_: Exception) { error = "Couldn’t share the year in review." }
            finally { busy = false }
        }
    }
    // A story: one card at a time, tap right for the next, left to go back, hold to pause.
    val cards = remember(review) { metrics(review).map { it.first } + "Monthly rhythm" + null }
    var at by remember { mutableIntStateOf(0) }
    var held by remember { mutableStateOf(false) }
    val progress = remember { Animatable(0f) }
    LaunchedEffect(at) { progress.snapTo(0f) }
    LaunchedEffect(at, held) {
        if (held || at == cards.lastIndex) return@LaunchedEffect
        progress.animateTo(1f, tween(((1f - progress.value) * 5000).toInt(), easing = LinearEasing))
        at++
    }
    val picture = remember(review, at, accent) { reviewImage(review, accent.toArgb(), cards[at], true).asImageBitmap() }
    Dialog(close, DialogProperties(usePlatformDefaultWidth = false)) {
        Column(Modifier.fillMaxSize().background(Color(0xFF0B0B10)).safeDrawingPadding().padding(12.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Row(horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                cards.indices.forEach { index ->
                    Box(Modifier.weight(1f).height(3.dp).clip(CircleShape).background(Color.White.copy(alpha = .2f))) {
                        val filled = if (index < at) 1f else if (index == at) progress.value else 0f
                        Box(Modifier.fillMaxWidth(filled).fillMaxHeight().background(Color.White))
                    }
                }
            }
            Row(verticalAlignment = Alignment.CenterVertically) {
                Heading("${review.year} in review", Modifier.weight(1f))
                GlassIconButton(Icons.Default.Close, "Close", close)
            }
            Box(Modifier.weight(1f).fillMaxWidth().pointerInput(cards) {
                detectTapGestures(onPress = { point ->
                    val started = System.currentTimeMillis()
                    held = true
                    val released = tryAwaitRelease()
                    held = false
                    if (released && System.currentTimeMillis() - started < 350)
                        at = (at + if (point.x < size.width / 3f) -1 else 1).coerceIn(0, cards.lastIndex)
                })
            }, contentAlignment = Alignment.Center) {
                Image(picture, cards[at] ?: "Full review", Modifier.clip(RoundedCornerShape(22.dp)))
            }
            error?.let { Secondary(it) }
            GlassButton({ send(cards[at]) }, prominent = true, enabled = !busy) {
                Icon(Icons.Default.Share, null, Modifier.size(17.dp))
                Text(if (busy) "Preparing image…" else "Share this card")
            }
        }
    }
}

private fun metrics(review: YearReview) = listOf(
    "Hours reading and listening" to String.format(Locale.US, "%.1f h", review.seconds / 3600),
    "Finished titles" to review.finished.toString(),
    "Top author" to (review.topAuthor ?: "No activity"),
    "Longest streak" to "${review.longestStreak} days",
)

private fun reviewImage(review: YearReview, accent: Int, card: String?, tall: Boolean = false): Bitmap {
    val height = if (card == null || tall) 1240 else 680
    val image = Bitmap.createBitmap(1000, height, Bitmap.Config.ARGB_8888)
    val canvas = AndroidCanvas(image)
    val paint = Paint(Paint.ANTI_ALIAS_FLAG)
    fun write(value: String, x: Float, y: Float, size: Float, color: Int, serif: Boolean = false) {
        paint.color = color
        paint.textSize = size
        paint.typeface = if (serif) Typeface.create(Typeface.SERIF, Typeface.BOLD) else Typeface.DEFAULT
        val fitting = paint.breakText(value, true, 855f - x + 72f, null)
        canvas.drawText(if (fitting < value.length) value.take(maxOf(0, fitting - 1)) + "…" else value, x, y, paint)
    }
    canvas.drawColor(0xff17141e.toInt())
    write("AIOBooks", 65f, 100f, 37f, accent)
    write("${review.year} in review", 65f, 205f, 76f, android.graphics.Color.WHITE, true)
    val highlight = metrics(review).firstOrNull { it.first == card }
    if (highlight != null) {
        write(highlight.first, 65f, 340f, 44f, 0xffd0c8d5.toInt())
        write(highlight.second, 65f, 520f, 116f, accent, true)
        return image
    }
    if (card == null) metrics(review).forEachIndexed { i, (name, value) ->
        val top = 260f + 150f * i
        paint.color = 0xff292432.toInt()
        canvas.drawRoundRect(RectF(62f, top, 938f, top + 130f), 24f, 24f, paint)
        write(name, 93f, top + 43f, 29f, 0xffd0c8d5.toInt())
        write(value, 93f, top + 103f, 53f, accent, true)
    }
    val chartBottom = if (card == null) 1128f else if (tall) 800f else 566f
    write("Monthly rhythm", 65f, chartBottom - 188f, 37f, android.graphics.Color.WHITE)
    val max = maxOf(1.0, review.months.maxOrNull() ?: 0.0)
    review.months.forEachIndexed { index, seconds ->
        val x = 70f + 73f * index
        val height = maxOf(5f, (150 * seconds / max).toFloat())
        paint.color = if (seconds > 0) accent else 0xff494050.toInt()
        canvas.drawRoundRect(RectF(x, chartBottom - height, x + 52f, chartBottom), 8f, 8f, paint)
        write(java.time.Month.of(index + 1).name.take(3), x, chartBottom + 42f, 21f, 0xffd0c8d5.toInt())
    }
    return image
}
