package me.febsho.aiobooks.feature.library

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Typeface
import android.text.Layout
import android.text.StaticLayout
import android.text.TextPaint
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.graphics.asImageBitmap
import kotlinx.coroutines.*
import me.febsho.aiobooks.core.AppModel
import me.febsho.aiobooks.feature.reader.translatePage
import me.febsho.aiobooks.feature.reader.translateText
import me.febsho.aiobooks.kit.*

internal suspend fun AppModel.translateLeaf(
    item: LibraryItem, file: Int, page: Int, leaf: Loaded, options: ReaderOptions, target: String,
    visual: Boolean, progress: (Double) -> Unit,
): Loaded {
    if (!visual && !offline) {
        try {
            while (true) {
                when (val reply = client.translatedPage(item.id, file, page, target, options)) {
                    is TranslationReply.Preparing -> { progress(reply.progress); delay(2000) }
                    is TranslationReply.Ready -> return if (reply.page.translated)
                        decodePage(reply.page.page(), item.id, file, page, options) else leaf
                }
            }
        } catch (e: ClientError.http) {
            if (e.status !in listOf(404, 501, 503)) throw e
        } catch (e: java.io.IOException) {
            if (!e.isConnectivityFailure) throw e
        }
    }
    return when {
        leaf.image != null -> Loaded(leaf.count, leaf.text, translatePage(leaf.image.asAndroidBitmap(), target, lettering = !visual).asImageBitmap())
        leaf.text.isNotBlank() -> Loaded(leaf.count, translateText(leaf.text, target), null)
        else -> leaf
    }
}

internal suspend fun textPageImage(text: String, font: Int, layout: String?): ImageBitmap = withContext(Dispatchers.Default) {
    val dimensions = layout?.split('x').orEmpty()
    val w = (dimensions.getOrNull(0)?.toIntOrNull() ?: 520).coerceIn(280, 1000) * 2
    val h = (dimensions.getOrNull(1)?.toIntOrNull() ?: 720).coerceIn(400, 1400) * 2
    val padding = 44
    val paint = TextPaint(android.graphics.Paint.ANTI_ALIAS_FLAG).apply {
        color = Color.BLACK
        textSize = font * 2f
        typeface = Typeface.SERIF
    }
    val paragraph = StaticLayout.Builder.obtain(text, 0, text.length, paint, w - padding * 2)
        .setLineSpacing(0f, 1.34f).setAlignment(Layout.Alignment.ALIGN_NORMAL).build()
    val page = Bitmap.createBitmap(w, maxOf(h, paragraph.height + padding * 2).coerceAtMost(4000), Bitmap.Config.ARGB_8888)
    Canvas(page).apply {
        drawColor(Color.WHITE)
        translate(padding.toFloat(), padding.toFloat())
        paragraph.draw(this)
    }
    page.asImageBitmap()
}
