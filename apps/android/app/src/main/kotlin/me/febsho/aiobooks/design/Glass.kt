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

// Keep the reader of a graphics layer outside its recording subtree.
@Composable
fun GlassHost(modifier: Modifier = Modifier, content: @Composable BoxScope.() -> Unit,
    overlay: @Composable BoxScope.() -> Unit) {
    val layer = rememberLayerBackdrop()
    val opaque = LocalReducedTransparency.current
    Box(modifier) {
        Box(if (opaque) Modifier else Modifier.layerBackdrop(layer), content = content)
        CompositionLocalProvider(LocalGlass provides layer) { overlay() }
    }
}

val LocalInCapsule = compositionLocalOf { false }

@Composable
fun GlassSurface(modifier: Modifier = Modifier, shape: CornerBasedShape = CircleShape,
    tint: Color = Color.Transparent, glow: Float = 0f, content: @Composable BoxScope.() -> Unit) {
    val canvas = LocalCanvasColor.current
    val backdrop = LocalGlass.current ?: rememberCanvasBackdrop { drawRect(canvas) }
    val base = Color(0xff39393e)
    val shine = glow.coerceIn(0f, 1f)
    val surface = if (LocalReducedTransparency.current) {
        Modifier.shadow(5.dp, shape).background(tint.compositeOver(base), shape)
            .background(Color.White.copy(alpha = shine * .12f), shape)
            .border(.5.dp, Color.White.copy(alpha = .24f), shape)
    } else Modifier.drawBackdrop(backdrop, shape = { shape }, effects = {
        vibrancy()
        blur(12.dp.toPx())
        lens(10.dp.toPx(), (12 + 6 * shine).dp.toPx(), depthEffect = true, chromaticAberration = true)
    }, highlight = { Highlight(width = (.35f + shine * .4f).dp) },
        shadow = { Shadow(14.dp, color = Color.Black.copy(alpha = .26f)) },
        onDrawSurface = {
            drawRect(base.copy(alpha = .56f))
            drawRect(tint)
            drawRect(Brush.verticalGradient(listOf(Color.White.copy(alpha = .09f), Color.Transparent)))
            if (shine > 0) drawRect(Brush.radialGradient(listOf(Color.White.copy(alpha = .32f * shine),
                Color.Transparent), radius = size.maxDimension * .65f))
        })
    Box(modifier.then(surface).clip(shape), contentAlignment = Alignment.Center, content = content)
}

@Composable
fun GlassButton(onClick: () -> Unit, modifier: Modifier = Modifier, prominent: Boolean = false,
    enabled: Boolean = true, tint: Color = LocalAccent.current,
    padding: PaddingValues = PaddingValues(horizontal = 16.dp, vertical = 9.dp),
    content: @Composable RowScope.() -> Unit) {
    val interaction = remember { MutableInteractionSource() }
    val pressed by interaction.collectIsPressedAsState()
    val p = animated(if (pressed) 1f else 0f, Motion.spring(.28f, .22f))
    GlassSurface(modifier.graphicsLayer {
        scaleX = 1 + .045f * p
        scaleY = 1 - .085f * p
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
