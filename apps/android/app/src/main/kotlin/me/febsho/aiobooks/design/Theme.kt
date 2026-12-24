package me.febsho.aiobooks.design

import android.animation.ValueAnimator
import android.database.ContentObserver
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.view.HapticFeedbackConstants
import androidx.compose.animation.core.*
import androidx.compose.animation.animateColorAsState
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.sp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.currentStateAsState
import kotlin.math.PI

object Theme {
    val backgrounds = mapOf("graphite" to "#0e0e11", "black" to "#000000", "midnight" to "#0a0f1f",
        "forest" to "#0a1411", "plum" to "#150d18")
    val accents = mapOf("Automatic" to "", "Peach" to "#f7bd83", "Gold" to "#ffd365",
        "Mint" to "#94dfce", "Blue" to "#8ab8ff", "Lilac" to "#c6a4ff", "Rose" to "#ff9bb3",
        "Coral" to "#ff8f70", "Lime" to "#a8e06c")
    fun rgb(hex: String) = Color(0xff000000L or ((hex.trim('#').toLongOrNull(16) ?: 0xf7bd83L) and 0xffffffL))
    fun background(theme: String) = rgb(backgrounds[theme] ?: "#0e0e11")
    fun accent(kind: String, accent: String = "") = rgb((accents[accent] ?: accent).ifEmpty {
        when (kind.lowercase()) {
            "ebook" -> "#94dfce"
            "comic" -> "#ffd365"
            "manga" -> "#ffac9a"
            else -> "#f7bd83"
        }
    })
    val bookHeading = TextStyle(fontFamily = FontFamily.Serif, fontSize = 34.sp, lineHeight = 41.sp, fontWeight = FontWeight.Bold)
    val shelfHeading = TextStyle(fontSize = 22.sp, lineHeight = 28.sp, fontWeight = FontWeight.Bold)
    val bookCaption = TextStyle(fontSize = 15.sp, lineHeight = 20.sp, fontWeight = FontWeight.SemiBold)
    val caption = TextStyle(fontSize = 12.sp, lineHeight = 16.sp)
    val secondary = Color(0x99ebebf5)
    val destructive = Color(0xffff453a)
}

val LocalCanvasColor = compositionLocalOf { Theme.background("graphite") }
val LocalAccent = compositionLocalOf { Theme.accent("audio") }
val LocalHaptics = compositionLocalOf { true }
val LocalReducedMotion = compositionLocalOf { false }
val LocalReducedTransparency = compositionLocalOf { false }
val LocalEffectsPaused = compositionLocalOf { false }

@Composable
fun AIOBooksTheme(theme: String = "graphite", accent: String = "", kind: String = "audio",
    motion: String = "full", reducedTransparency: Boolean = false, automatic: Color? = null, content: @Composable () -> Unit) {
    val canvas = Theme.background(theme)
    val target = automatic?.takeIf { accent.isBlank() || accent == "Automatic" } ?: Theme.accent(kind, accent)
    val lifecycle = LocalLifecycleOwner.current.lifecycle.currentStateAsState()
    val resolver = LocalView.current.context.contentResolver
    var disabled by remember { mutableStateOf(!ValueAnimator.areAnimatorsEnabled()) }
    DisposableEffect(resolver) {
        val observer = object : ContentObserver(Handler(Looper.getMainLooper())) {
            override fun onChange(selfChange: Boolean) { disabled = !ValueAnimator.areAnimatorsEnabled() }
        }
        resolver.registerContentObserver(Settings.Global.getUriFor(Settings.Global.ANIMATOR_DURATION_SCALE), false, observer)
        onDispose { resolver.unregisterContentObserver(observer) }
    }
    val reduceMotion = disabled || motion == "reduced"
    val tint by animateColorAsState(target, if (reduceMotion) snap() else tween(360), label = "Accent colour")
    MaterialTheme(
        colorScheme = darkColorScheme(primary = tint, secondary = tint, onPrimary = Color.Black,
            background = canvas, onBackground = Color.White, surface = canvas, onSurface = Color.White,
            onSurfaceVariant = Theme.secondary, error = Theme.destructive),
        typography = Typography(displaySmall = Theme.bookHeading, titleLarge = Theme.shelfHeading,
            titleSmall = Theme.bookCaption, bodyLarge = TextStyle(fontSize = 17.sp, lineHeight = 22.sp),
            bodyMedium = TextStyle(fontSize = 15.sp, lineHeight = 20.sp), bodySmall = Theme.caption)
    ) {
        CompositionLocalProvider(LocalCanvasColor provides canvas, LocalAccent provides tint,
            LocalReducedMotion provides reduceMotion,
            LocalReducedTransparency provides reducedTransparency,
            LocalEffectsPaused provides (lifecycle.value != Lifecycle.State.RESUMED),
            LocalContentColor provides Color.White) {
            ProvideTextStyle(MaterialTheme.typography.bodyLarge) {
                Box(Modifier.background(canvas)) { content() }
            }
        }
    }
}

@Composable
fun PauseEffects(paused: Boolean, content: @Composable () -> Unit) =
    CompositionLocalProvider(LocalEffectsPaused provides (paused || LocalEffectsPaused.current), content = content)

object Motion {
    val easeInOut = CubicBezierEasing(.42f, 0f, .58f, 1f)
    val easeOut = CubicBezierEasing(0f, 0f, .58f, 1f)
    // Unit mass, angular frequency 2π / perceptual duration.
    fun <T> spring(duration: Float = .5f, bounce: Float = 0f): SpringSpec<T> {
        val omega = (2 * PI / duration).toFloat()
        val damping = if (bounce < 0) 1f / (1 + bounce) else 1 - bounce
        return androidx.compose.animation.core.spring(damping, omega * omega)
    }
    fun <T> smooth(duration: Float = .5f) = spring<T>(duration)
    fun <T> snappy(duration: Float = .5f) = spring<T>(duration, .15f)
}

internal val still: Boolean @Composable get() = LocalReducedMotion.current || LocalEffectsPaused.current

@Composable
internal fun animated(value: Float, spec: AnimationSpec<Float> = Motion.snappy()): Float =
    if (still) value else animateFloatAsState(value, spec, label = "Motion").value

enum class Haptic { Selection, Impact, Success, Error }

@Composable
fun rememberHaptic(): (Haptic) -> Unit {
    val view = LocalView.current
    val enabled = LocalHaptics.current && !still
    return remember(view, enabled) {
        { kind: Haptic ->
            if (enabled) view.performHapticFeedback(when (kind) {
                Haptic.Selection -> HapticFeedbackConstants.CLOCK_TICK
                Haptic.Impact -> HapticFeedbackConstants.CONTEXT_CLICK
                Haptic.Success -> HapticFeedbackConstants.CONFIRM
                Haptic.Error -> HapticFeedbackConstants.REJECT
            })
            Unit
        }
    }
}
