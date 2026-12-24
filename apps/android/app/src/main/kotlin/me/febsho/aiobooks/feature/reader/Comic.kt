package me.febsho.aiobooks.feature.reader

import android.graphics.*
import android.text.Layout
import android.text.StaticLayout
import android.text.TextPaint
import com.google.mlkit.nl.languageid.LanguageIdentification
import com.google.mlkit.nl.translate.TranslateLanguage
import com.google.mlkit.nl.translate.Translation
import com.google.mlkit.nl.translate.TranslatorOptions
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.japanese.JapaneseTextRecognizerOptions
import java.nio.ByteBuffer
import java.util.Locale
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException
import kotlinx.coroutines.*
import me.febsho.aiobooks.kit.*

private suspend fun <T> com.google.android.gms.tasks.Task<T>.await(): T = suspendCancellableCoroutine { c ->
    addOnSuccessListener { c.resume(it) }
    addOnFailureListener { c.resumeWithException(it) }
    addOnCanceledListener { c.cancel() }
}

suspend fun detectPanels(image: Bitmap, rtl: Boolean): List<ComicPanel> = withContext(Dispatchers.Default) {
    val factor = minOf(1.0, 512.0 / maxOf(image.width, image.height))
    val w = (image.width * factor).toInt()
    val h = (image.height * factor).toInt()
    if (w < 64 || h < 64) return@withContext emptyList()
    val pixels = IntArray(w * h)
    Bitmap.createScaledBitmap(image, w, h, true).getPixels(pixels, 0, w, 0, 0, w, h)
    PanelDetector.panels(pixels, w, h, rtl)
}

private class Bubble(var text: String, var box: Rect, val lines: MutableList<Rect>)

private suspend fun bubbles(image: Bitmap): List<Bubble> {
    val found = TextRecognition.getClient(JapaneseTextRecognizerOptions.Builder().build())
        .use { it.process(InputImage.fromBitmap(image, 0)).await() }
    val result = mutableListOf<Bubble>()
    for (line in found.textBlocks.flatMap { it.lines }.sortedBy { it.boundingBox?.top ?: 0 }) {
        val rect = line.boundingBox ?: continue
        val bubble = result.firstOrNull { b ->
            val last = b.lines.last()
            val height = minOf(last.height(), rect.height())
            val overlap = minOf(last.right, rect.right) - maxOf(last.left, rect.left)
            rect.top - last.bottom < height * .9 && rect.top > last.top && overlap > minOf(last.width(), rect.width()) * .3
        }
        if (bubble != null) {
            bubble.text = if (bubble.text.endsWith("-")) bubble.text.dropLast(1) + line.text else bubble.text + " " + line.text
            bubble.box.union(rect)
            bubble.lines += rect
        } else result += Bubble(line.text, Rect(rect), mutableListOf(rect))
    }
    // Comic lettering is mostly capitals, which translates badly. Page numbers and noise are skipped.
    return result.filter { b -> b.text.count { it.isLetter() } > 1 }.onEach { b ->
        if (b.text == b.text.uppercase()) b.text = b.text.lowercase().replaceFirstChar { it.uppercase() }
            .replace(Regex("""\bi\b"""), "I")
    }
}

/** Lettering of a comic page in reading order, for recaps. */
suspend fun readText(image: Bitmap, rtl: Boolean): String = withContext(Dispatchers.Default) {
    val band = maxOf(1, image.height / 6)
    bubbles(image).sortedWith(compareBy<Bubble> { it.box.top / band }.thenBy { if (rtl) -it.box.left else it.box.left })
        .joinToString("\n") { it.text }
}

private fun erase(image: Bitmap, lines: List<Rect>): Bitmap {
    val page = image.copy(Bitmap.Config.ARGB_8888, true)
    val buffer = ByteBuffer.allocate(page.byteCount)
    page.copyPixelsToBuffer(buffer)
    val rgba = buffer.array()
    PanelEditing.empty(rgba, page.width, lines.map { CGRect(it.left - 2, it.top - 2, it.width() + 4, it.height() + 4) })
    page.copyPixelsFromBuffer(ByteBuffer.wrap(rgba))
    return page
}

suspend fun emptyBubbles(image: Bitmap): Bitmap = withContext(Dispatchers.Default) {
    val lines = bubbles(image).flatMap { it.lines }
    if (lines.isEmpty()) image else erase(image, lines)
}

val translationLanguages = listOf("de", "en", "fr", "es", "it", "pt", "nl", "pl", "tr", "ja")
fun languageName(code: String): String = Locale.forLanguageTag(code).getDisplayLanguage(Locale.ENGLISH)

/** Reads the speech bubbles of a page and letters their translation back into them, on the device. */
suspend fun translatePage(image: Bitmap, target: String, lettering: Boolean = false): Bitmap = withContext(Dispatchers.Default) {
    val found = bubbles(image)
    if (found.isEmpty()) return@withContext image
    val sample = found.joinToString(" ") { it.text }.take(2000)
    val source = LanguageIdentification.getClient().use { it.identifyLanguage(sample).await() }
    val from = TranslateLanguage.fromLanguageTag(source) ?: error("The language couldn’t be detected.")
    val to = TranslateLanguage.fromLanguageTag(target) ?: error("This translation language isn’t supported.")
    if (from == to) return@withContext image
    val texts = Translation.getClient(TranslatorOptions.Builder().setSourceLanguage(from).setTargetLanguage(to).build())
        .use { translator ->
            translator.downloadModelIfNeeded().await()
            found.map { translator.translate(it.text).await() }
        }
    val page = erase(image, found.flatMap { it.lines })
    val canvas = Canvas(page)
    found.forEachIndexed { i, bubble ->
        val line = bubble.lines.sumOf { it.height() }.toFloat() / bubble.lines.size
        val width = (bubble.box.width() * 1.12f).toInt().coerceAtLeast(20)
        val height = bubble.box.height() + line * 1.3f
        val first = bubble.lines[0]
        val pixel = page.getPixel((first.left - 2).coerceIn(0, page.width - 1), (first.top - 2).coerceIn(0, page.height - 1))
        val paint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = if (Color.red(pixel) + Color.green(pixel) + Color.blue(pixel) < 360) Color.WHITE else Color.BLACK
            textSize = line * .95f
            typeface = if (lettering) Typeface.SERIF else Typeface.create("casual", Typeface.BOLD)
        }
        fun layout() = StaticLayout.Builder.obtain(texts[i], 0, texts[i].length, paint, width)
            .setAlignment(Layout.Alignment.ALIGN_CENTER).build()
        var text = layout()
        while (text.height > height && paint.textSize > 8) {
            paint.textSize *= .92f
            text = layout()
        }
        canvas.save()
        canvas.translate(bubble.box.centerX() - width / 2f, bubble.box.centerY() - text.height / 2f)
        text.draw(canvas)
        canvas.restore()
    }
    page
}

internal suspend fun translateText(text: String, target: String): String = withContext(Dispatchers.Default) {
    val source = LanguageIdentification.getClient().use { it.identifyLanguage(text.take(2000)).await() }
    val from = TranslateLanguage.fromLanguageTag(source) ?: error("The language couldn’t be detected.")
    val to = TranslateLanguage.fromLanguageTag(target) ?: error("This translation language isn’t supported.")
    if (from == to) return@withContext text
    Translation.getClient(TranslatorOptions.Builder().setSourceLanguage(from).setTargetLanguage(to).build()).use { translator ->
        translator.downloadModelIfNeeded().await()
        text.split('\n').map { if (it.isBlank()) it else translator.translate(it).await() }.joinToString("\n")
    }
}
