package me.febsho.aiobooks.design

import android.content.Context
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import kotlin.math.cos
import kotlin.math.floor
import kotlin.math.sin

/** The moving decoration behind a page. The names match the web app, so the setting carries over. */
val backdropStyles = listOf("off" to "None", "stars" to "Starry sky", "aurora" to "Aurora", "bubbles" to "Bubbles")

data class BackdropSetting(val style: String = "off", val everywhere: Boolean = false)

val LocalBackdrop = compositionLocalOf { BackdropSetting() }

/** How far the device is tilted. Both values lie between -1 and 1. */
@Composable
private fun rememberTilt(active: Boolean): State<Offset> {
    val context = LocalContext.current
    val tilt = remember { mutableStateOf(Offset.Zero) }
    DisposableEffect(active) {
        val manager = context.getSystemService(Context.SENSOR_SERVICE) as SensorManager
        val sensor = manager.getDefaultSensor(Sensor.TYPE_GRAVITY)
            ?: manager.getDefaultSensor(Sensor.TYPE_ACCELEROMETER)
        val listener = object : SensorEventListener {
            override fun onSensorChanged(event: SensorEvent) {
                // A phone held at reading angle is the middle.
                val x = (-event.values[0] / 5f).coerceIn(-1f, 1f)
                val y = ((event.values[1] - 6f) / 5f).coerceIn(-1f, 1f)
                tilt.value = Offset(tilt.value.x * .85f + x * .15f, tilt.value.y * .85f + y * .15f)
            }
            override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) = Unit
        }
        if (active && sensor != null) manager.registerListener(listener, sensor, SensorManager.SENSOR_DELAY_UI)
        onDispose { manager.unregisterListener(listener) }
    }
    return tilt
}

@Composable
fun Backdrop(style: String, moving: Boolean, accent: Color) {
    var time by remember { mutableFloatStateOf(0f) }
    val tilt = rememberTilt(moving)
    LaunchedEffect(moving) {
        if (!moving) return@LaunchedEffect
        var last = withFrameNanos { it }
        while (true) withFrameNanos { now ->
            // Thirty steps a second are enough for slow decoration.
            if (now - last >= 32_000_000) {
                time += (now - last) / 1e9f
                last = now
            }
        }
    }
    Canvas(Modifier.fillMaxSize()) {
        when (style) {
            "stars" -> stars(time, tilt.value)
            "aurora" -> aurora(time, tilt.value, accent)
            "bubbles" -> bubbles(time, tilt.value, accent)
        }
    }
}

/** A repeatable value between 0 and 1, so every frame draws the same sky. */
private fun random(index: Int, salt: Float): Float {
    val value = sin(index * 12.9898 + salt * 78.233) * 43758.5453
    return (value - floor(value)).toFloat()
}

private fun DrawScope.stars(time: Float, tilt: Offset) {
    for (index in 0 until 150) {
        val depth = index % 3 + 1
        val x = (random(index, 1f) * size.width + (time * depth * 1.6f + tilt.x * depth * 16).dp.toPx()).mod(size.width)
        val y = (random(index, 2f) * size.height + (tilt.y * depth * 16).dp.toPx()).mod(size.height)
        val twinkle = .65f + .35f * sin(time * (.6f + random(index, 3f)) + index)
        val radius = (.7f + depth * .42f * random(index, 4f)).dp.toPx()
        drawCircle(Color.White.copy(alpha = (.22f + .2f * depth * twinkle).coerceIn(0f, 1f)), radius, Offset(x, y))
    }
}

private fun DrawScope.aurora(time: Float, tilt: Offset, accent: Color) {
    listOf(accent, Color(0xff63e6be), Color(0xff5e5ce6)).forEachIndexed { index, color ->
        val phase = time * .12f + index * 2.1f
        val center = Offset(size.width * (.5f + .3f * sin(phase)) + (tilt.x * 40).dp.toPx(),
            size.height * (.2f + index * .11f + .05f * cos(phase * 1.3f)) + (tilt.y * 30).dp.toPx())
        val radius = size.width * .7f
        drawCircle(Brush.radialGradient(listOf(color.copy(alpha = .28f), Color.Transparent), center, radius), radius, center)
    }
}

private fun DrawScope.bubbles(time: Float, tilt: Offset, accent: Color) {
    for (index in 0 until 26) {
        val radius = (6 + random(index, 1f) * 34).dp.toPx()
        val x = random(index, 2f) * size.width + (sin(time * .3f + index) * 14).dp.toPx() + tilt.x * radius
        val span = size.height + radius * 2
        val y = (random(index, 3f) * span - (time * (6 + random(index, 4f) * 14)).dp.toPx()).mod(span) - radius
        val center = Offset(x, y + tilt.y * radius)
        drawCircle(accent.copy(alpha = .07f), radius, center)
        drawCircle(Color.White.copy(alpha = .12f), radius, center, style = Stroke(1.dp.toPx()))
    }
}
