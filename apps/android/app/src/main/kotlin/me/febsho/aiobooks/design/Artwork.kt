package me.febsho.aiobooks.design

import android.graphics.Bitmap
import androidx.compose.runtime.*
import androidx.compose.ui.graphics.*
import kotlinx.coroutines.*
import java.util.WeakHashMap
import kotlin.math.*

private val palettes = WeakHashMap<Bitmap, List<Color>>()

private class Bucket {
    var x = 0.0
    var y = 0.0
    var saturation = 0.0
    var lightness = 0.0
    var score = 0.0
    var count = 0
}

suspend fun artworkColors(image: ImageBitmap): List<Color> = withContext(Dispatchers.Default) {
    val bitmap = image.asAndroidBitmap()
    synchronized(palettes) { palettes[bitmap] }?.let { return@withContext it }
    val sample = Bitmap.createScaledBitmap(bitmap, 32, 32, true)
    val pixels = IntArray(1024)
    val readable = if (sample.config == Bitmap.Config.HARDWARE) sample.copy(Bitmap.Config.ARGB_8888, false) else sample
    readable.getPixels(pixels, 0, 32, 0, 0, 32, 32)
    ensureActive()
    val buckets = Array(13) { Bucket() }
    for (pixel in pixels) {
        val alpha = pixel ushr 24
        if (alpha < 128) continue
        val factor = alpha / 65025.0
        val r = (pixel shr 16 and 255) * factor
        val g = (pixel shr 8 and 255) * factor
        val b = (pixel and 255) * factor
        val hi = maxOf(r, g, b)
        val lo = minOf(r, g, b)
        val d = hi - lo
        val l = (hi + lo) / 2
        val s = if (d == 0.0) 0.0 else d / (1 - abs(2 * l - 1))
        val h = when {
            d == 0.0 -> 0.0
            hi == r -> ((g - b) / d + 6) % 6
            hi == g -> (b - r) / d + 2
            else -> (r - g) / d + 4
        }
        with(buckets[if (s < .14) 12 else (h * 2).roundToInt() % 12]) {
            x += cos(h * PI / 3)
            y += sin(h * PI / 3)
            saturation += s
            lightness += l
            score += if (s < .14) .15 else .3 + s * (1 - abs(l - .5))
            count++
        }
    }
    val best = buckets.filter { it.count > 0 }.sortedByDescending { it.score }
    val result = if (best.isEmpty()) emptyList() else listOf(.40, .32, .22).mapIndexed { i, limit ->
        val bucket = best.getOrElse(i) { best.first() }
        val hue = (atan2(bucket.y, bucket.x) / (2 * PI) + 1) % 1
        val s = min(.72, bucket.saturation / bucket.count)
        val l = (bucket.lightness / bucket.count).coerceIn(.16, limit)
        val brightness = l + s * min(l, 1 - l)
        Color.hsv((hue * 360).toFloat(), (2 * (1 - l / brightness)).toFloat(), brightness.toFloat())
    }
    synchronized(palettes) { palettes[bitmap] = result }
    result
}

@Composable
fun rememberArtworkColors(image: ImageBitmap?): List<Color> {
    var colors by remember(image) { mutableStateOf(emptyList<Color>()) }
    val active = !LocalEffectsPaused.current
    LaunchedEffect(image, active) {
        if (active && image != null) colors = artworkColors(image)
    }
    return colors
}
