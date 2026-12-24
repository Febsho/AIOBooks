package me.febsho.aiobooks.design

import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.foundation.clickable
import androidx.compose.foundation.*
import androidx.compose.foundation.interaction.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.CornerBasedShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.*
import androidx.compose.ui.graphics.*
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import com.kyant.backdrop.Backdrop
import com.kyant.backdrop.backdrops.*
import com.kyant.backdrop.drawBackdrop
import com.kyant.backdrop.effects.*
import com.kyant.backdrop.highlight.Highlight
import com.kyant.backdrop.shadow.Shadow

private val LocalGlass = compositionLocalOf<Backdrop?> { null }

@Composable
internal fun rememberGlassBackdrop(): Backdrop? {
    if (android.os.Build.VERSION.SDK_INT < 33 || LocalReducedTransparency.current ||
        !androidx.compose.ui.platform.LocalView.current.isHardwareAccelerated) return null
    return rememberLayerBackdrop()
}

internal fun Modifier.recordGlass(backdrop: Backdrop?) =
    if (backdrop is LayerBackdrop) layerBackdrop(backdrop) else this

@Composable
internal fun GlassBackdrop(backdrop: Backdrop?, content: @Composable () -> Unit) =
    CompositionLocalProvider(LocalGlass provides backdrop, content = content)

// Draw the sampling surfaces outside the recorded subtree so they never sample themselves.
@Composable
fun GlassHost(modifier: Modifier = Modifier, content: @Composable BoxScope.() -> Unit,
    overlay: @Composable BoxScope.() -> Unit) {
    val layer = rememberGlassBackdrop()
    Box(modifier) {
        Box(Modifier.recordGlass(layer), content = content)
        GlassBackdrop(layer) { overlay() }
    }
}

val LocalInCapsule = compositionLocalOf { false }

@Composable
fun GlassSurface(modifier: Modifier = Modifier, shape: CornerBasedShape = CircleShape,
    tint: Color = Color.Transparent, glow: Float = 0f, refract: Boolean = true,
    content: @Composable BoxScope.() -> Unit) {
    val opaque = LocalReducedTransparency.current
    val backdrop = LocalGlass.current?.takeIf { refract && !opaque }
    val dark = Color(0xff24242b)
    val shine = glow.coerceIn(0f, 1f)
    val staticRim = remember {
        Brush.linearGradient(0f to Color.White.copy(alpha = .46f), .31f to Color.White.copy(alpha = .12f),
            .67f to Color.White.copy(alpha = .09f), 1f to Color.White.copy(alpha = .34f))
    }
    val surface = if (backdrop == null) {
        Modifier.shadow(if (refract) 5.dp else 0.dp, shape)
            .background(tint.compositeOver(if (opaque) dark else Color(0xee27272e)), shape)
            .background(Brush.verticalGradient(listOf(Color.White.copy(alpha = .09f + shine * .17f),
                Color.Transparent, Color.Black.copy(alpha = .12f))), shape)
            .border(.75.dp, staticRim, shape)
    } else Modifier.drawBackdrop(backdrop, shape = { shape }, effects = {
        // Backdrop builds a RenderEffect chain and uses its AGSL lens for the rim displacement.
        blur(9.dp.toPx())
        lens(8.dp.toPx(), 12.dp.toPx(), depthEffect = true, chromaticAberration = true)
    }, highlight = { Highlight(width = .8.dp) },
        shadow = { Shadow(9.dp, color = Color.Black.copy(alpha = .33f)) },
        onDrawSurface = {
            drawRect(dark.copy(alpha = .74f))
            drawRect(tint)
            drawRect(Brush.verticalGradient(0f to Color.White.copy(alpha = .17f), .44f to Color.Transparent,
                1f to Color.Black.copy(alpha = .20f)))
            if (shine > 0) drawRect(Brush.radialGradient(listOf(Color.White.copy(alpha = .29f * shine),
                Color.Transparent), center = Offset(size.width * .32f, 0f), radius = size.maxDimension * .65f))
        }).border(.65.dp, staticRim, shape)
    Box(modifier.then(surface).clip(shape), contentAlignment = Alignment.Center, content = content)
}

@Composable
internal fun GlassWindow() {
    val view = androidx.compose.ui.platform.LocalView.current
    val reduced = LocalReducedTransparency.current
    val window = (view.parent as? androidx.compose.ui.window.DialogWindowProvider)?.window
    DisposableEffect(window, reduced) {
        if (window != null && !reduced && android.os.Build.VERSION.SDK_INT >= 31) {
            val attributes = window.attributes
            attributes.blurBehindRadius = 20
            window.attributes = attributes
            window.addFlags(android.view.WindowManager.LayoutParams.FLAG_BLUR_BEHIND)
        }
        onDispose { window?.clearFlags(android.view.WindowManager.LayoutParams.FLAG_BLUR_BEHIND) }
    }
}

@Composable
fun GlassButton(onClick: () -> Unit, modifier: Modifier = Modifier, prominent: Boolean = false,
    enabled: Boolean = true, tint: Color = LocalAccent.current,
    padding: PaddingValues = PaddingValues(horizontal = 16.dp, vertical = 9.dp),
    content: @Composable RowScope.() -> Unit) {
    val interaction = remember { MutableInteractionSource() }
    val pressed by interaction.collectIsPressedAsState()
    val p = if (LocalReducedMotion.current) 0f else animated(if (pressed) 1f else 0f, Motion.spring(.28f, .22f))
    GlassSurface(modifier.graphicsLayer {
        scaleX = 1 - .035f * p
        scaleY = 1 - .065f * p
        alpha = if (enabled) 1f else .45f
    }.clip(CircleShape).clickable(interaction, null, enabled, role = Role.Button, onClick = onClick),
        tint = if (prominent) tint.copy(alpha = .91f) else Color.Transparent, glow = p) {
        CompositionLocalProvider(LocalContentColor provides if (prominent) Color.Black else tint) {
            ProvideTextStyle(Theme.bookCaption) {
                Row(Modifier.defaultMinSize(48.dp, 48.dp).padding(padding),
                    Arrangement.spacedBy(6.dp, Alignment.CenterHorizontally), Alignment.CenterVertically, content)
            }
        }
    }
}

@Composable
fun GlassIconButton(icon: ImageVector, label: String, onClick: () -> Unit,
    modifier: Modifier = Modifier, enabled: Boolean = true, prominent: Boolean = false) {
    if (LocalInCapsule.current) {
        // Inside a shared capsule the button brings no glass of its own.
        Box(modifier.size(width = 52.dp, height = 48.dp).clip(CircleShape).clickable(enabled, role = Role.Button, onClick = onClick),
            contentAlignment = Alignment.Center) {
            Icon(icon, label, Modifier.size(24.dp), tint = LocalAccent.current)
        }
        return
    }
    GlassButton(onClick, modifier.size(48.dp), prominent, enabled,
        if (prominent) LocalAccent.current else Color.White, PaddingValues(0.dp)) {
        Icon(icon, label, Modifier.size(22.dp))
    }
}
