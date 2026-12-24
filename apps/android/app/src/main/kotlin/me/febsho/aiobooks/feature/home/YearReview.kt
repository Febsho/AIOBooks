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
    BookSheet(close) {
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(20.dp),
            verticalArrangement = Arrangement.spacedBy(15.dp)) {
            Heading("${review.year} in review")
            metrics(review).forEach { (name, value) ->
                FormRow(name, chevron = false) { Text(value, style = Theme.bookCaption, color = accent) }
            }
            Text("Monthly rhythm", style = Theme.shelfHeading)
            Canvas(Modifier.fillMaxWidth().height(100.dp)) {
                val max = review.months.maxOrNull()?.coerceAtLeast(1.0) ?: 1.0
                val step = size.width / 12
                review.months.forEachIndexed { index, seconds ->
                    val h = maxOf(3.dp.toPx(), (seconds / max).toFloat() * size.height)
                    drawRect(accent.copy(alpha = if (seconds > 0) .92f else .24f),
                        Offset(index * step + step * .14f, size.height - h), Size(step * .72f, h))
                }
            }
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) { Secondary("January"); Secondary("December") }
            error?.let { Secondary(it) }
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                GlassButton({ send(null) }, prominent = true, enabled = !busy) {
                    Text(if (busy) "Preparing image…" else "Share full review")
                }
                GlassMenuButton(Icons.Default.Share, "Share an individual card",
                    (metrics(review).map { it.first } + "Monthly rhythm").map { label ->
                        BookAction(label, enabled = !busy) { send(label) }
                    })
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

private fun reviewImage(review: YearReview, accent: Int, card: String?): Bitmap {
    val height = if (card == null) 1240 else 680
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
    val chartBottom = if (card == null) 1128f else 566f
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
