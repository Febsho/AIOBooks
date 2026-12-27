package me.febsho.aiobooks.design

import android.graphics.RuntimeShader
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.*
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.*
import androidx.compose.foundation.layout.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.composed
import androidx.compose.ui.draw.*
import androidx.compose.ui.graphics.*
import androidx.compose.ui.input.pointer.*
import androidx.compose.ui.layout.*
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.delay
import java.time.Instant
import kotlin.math.abs

private const val MESH = """
uniform float2 extent;
layout(color) uniform half4 a;
layout(color) uniform half4 b;
layout(color) uniform half4 c;
layout(color) uniform half4 base;

// Invert each of the four warped cells, then blend with zero slope at seams.
half4 cell(float2 p, float2 l, float2 r, float2 bl, float2 br,
           half4 tlc, half4 trc, half4 blc, half4 brc) {
    float2 uv = float2(0.5);
    for (int i = 0; i < 5; i++) {
        float2 x = mix(l, bl, uv.y);
        float2 y = mix(r, br, uv.y);
        uv.x = clamp((p.x-x.x)/(y.x-x.x), 0.0, 1.0);
        x = mix(l, r, uv.x);
        y = mix(bl, br, uv.x);
        uv.y = clamp((p.y-x.y)/(y.y-x.y), 0.0, 1.0);
    }
    uv = uv*uv*(3.0-2.0*uv);
    return mix(mix(tlc,trc,half(uv.x)), mix(blc,brc,half(uv.x)), half(uv.y));
}
half4 main(float2 xy) {
    float2 p = xy/extent;
    float2 t = float2(0.55,0), m = float2(0.34,0.38), d = float2(0.5,1);
    float2 l = float2(0,0.42), r = float2(1,0.57);
    bool top = p.y < (p.x < m.x ? mix(l.y,m.y,p.x/m.x) : mix(m.y,r.y,(p.x-m.x)/(1.0-m.x)));
    bool left = p.x < (p.y < m.y ? mix(t.x,m.x,p.y/m.y) : mix(m.x,d.x,(p.y-m.y)/(1.0-m.y)));
    if (top && left) return cell(p,float2(0),t,l,m,a,b,c,base);
    if (top) return cell(p,t,float2(1,0),m,r,b,base,base,a);
    if (left) return cell(p,l,m,float2(0,1),d,c,base,base,base);
    return cell(p,m,r,d,float2(1),base,a,base,b);
}
"""

private class Lights {
    val entries = mutableStateMapOf<Any, List<Color>>()
    val order = mutableStateListOf<Any>()
}
private val LocalLights = compositionLocalOf<Lights?> { null }

@Composable
fun ArtworkLight(colors: List<Color>) {
    val lights = LocalLights.current ?: return
    val token = remember { Any() }
    DisposableEffect(lights) {
        lights.order.add(token)
        onDispose { lights.entries.remove(token); lights.order.remove(token) }
    }
    SideEffect { lights.entries[token] = colors }
}

internal fun Modifier.visibility(visible: MutableState<Boolean>) = onGloballyPositioned {
    val bounds = it.boundsInWindow()
    visible.value = bounds.width * bounds.height >= .01f * it.size.width * it.size.height && !bounds.isEmpty
}

@Composable
fun LivingCanvas(colors: List<Color> = emptyList(), modifier: Modifier = Modifier,
    paused: Boolean = false, overview: Boolean = false, content: @Composable BoxScope.() -> Unit) {
    val lights = remember { Lights() }
    val visible = remember { mutableStateOf(true) }
    val palette = colors.ifEmpty {
        lights.order.firstNotNullOfOrNull { lights.entries[it]?.takeIf(List<Color>::isNotEmpty) }.orEmpty()
    }
    PauseEffects(paused || !visible.value) {
        GlassHost(modifier.fillMaxSize().visibility(visible), content = {
            Box(Modifier.fillMaxSize().clipToBounds().background(LocalCanvasColor.current), contentAlignment = androidx.compose.ui.Alignment.Center) {
                if (!LocalReducedTransparency.current) {
                    Mesh(palette)
                    val backdrop = LocalBackdrop.current
                    if (backdrop.style != "off" && (overview || backdrop.everywhere))
                        Backdrop(backdrop.style, !still, LocalAccent.current)
                }
            }
        }) {
            CompositionLocalProvider(LocalLights provides lights) { content() }
        }
    }
}

@Composable
private fun Mesh(colors: List<Color>) {
    val move = !still
    val drift = remember { Animatable(0f) }
    LaunchedEffect(colors, move) {
        if (move) drift.animateTo(if (drift.value > 0) -1f else 1f, tween(6000, easing = Motion.easeInOut))
    }
    @Composable fun tone(color: Color) = if (!move) color else
        animateColorAsState(color, tween(700, easing = Motion.easeInOut), label = "Light").value
    val a = tone(colors.firstOrNull() ?: LocalAccent.current)
    val b = tone(colors.getOrNull(1) ?: Color(0xff5e5ce6))
    val c = tone(colors.lastOrNull() ?: Color(0xff40c8e0))
    val base = LocalCanvasColor.current
    val shader = remember { if (android.os.Build.VERSION.SDK_INT >= 33) RuntimeShader(MESH) else null }
    val opacity = animated(if (colors.isEmpty()) .19f else .55f, tween(700, easing = Motion.easeInOut))
    Box(Modifier.fillMaxSize(1f / 3).graphicsLayer {
        scaleX = 4.26f
        scaleY = 4.26f
        translationX = size.width * drift.value * .48f
        translationY = -size.height * drift.value * .33f
        alpha = opacity
        compositingStrategy = CompositingStrategy.Offscreen
    }.drawWithCache {
        val brush = if (android.os.Build.VERSION.SDK_INT >= 33 && shader != null) {
            shader.setFloatUniform("extent", size.width, size.height)
            shader.setColorUniform("a", a.toArgb())
            shader.setColorUniform("b", b.toArgb())
            shader.setColorUniform("c", c.toArgb())
            shader.setColorUniform("base", base.toArgb())
            ShaderBrush(shader)
        } else Brush.linearGradient(listOf(a.copy(alpha = .7f), base, b.copy(alpha = .6f), c.copy(alpha = .5f)))
        onDrawBehind { drawRect(brush) }
    })
}

fun Modifier.rise(index: Int = 0, lazyCell: Boolean = false): Modifier = composed {
    val visible = remember { mutableStateOf(false) }
    val calm = still
    val value = remember { Animatable(if (calm) 1f else 0f) }
    var started by remember { mutableStateOf(false) }
    LaunchedEffect(visible.value, calm) {
        if (calm || started) value.snapTo(1f)
        else if (visible.value) {
            started = true
            delay((index % 5) * 55L)
            value.animateTo(1f, Motion.smooth(.48f))
        }
    }
    this.then(if (lazyCell) Modifier.onPlaced { visible.value = true } else Modifier.visibility(visible)).graphicsLayer {
        translationY = 18.dp.toPx() * (1 - value.value)
        alpha = .55f + .45f * value.value
    }
}

fun Modifier.driftingCover(): Modifier = composed {
    val visible = remember { mutableStateOf(false) }
    val active = !still && visible.value
    var direction by remember(active) { mutableIntStateOf(0) }
    val angle = if (active) animated(direction * 13f, Motion.spring(.38f, .23f)) else 0f
    this.visibility(visible).pointerInput(active) {
        if (!active) return@pointerInput
        awaitEachGesture {
            val down = awaitFirstDown(false, PointerEventPass.Initial)
            var horizontal = false
            try {
                while (true) {
                    val change = awaitPointerEvent(PointerEventPass.Initial).changes.firstOrNull { it.id == down.id } ?: break
                    if (!change.pressed) break
                    val delta = change.position - down.position
                    if (!horizontal && delta.getDistance() < viewConfiguration.touchSlop) continue
                    if (!horizontal && abs(delta.y) >= abs(delta.x)) break
                    horizontal = true
                    direction = if (delta.x < 0) -1 else 1
                }
            } finally { direction = 0 }
        }
    }.graphicsLayer {
        rotationX = -.35f * angle
        rotationY = angle
        cameraDistance = size.maxDimension / .65f
    }
}

@Composable
fun MinuteClock(content: @Composable (Instant) -> Unit) {
    var date by remember { mutableStateOf(Instant.now()) }
    val visible = remember { mutableStateOf(false) }
    val running = !LocalEffectsPaused.current && visible.value
    LaunchedEffect(running) {
        while (running) {
            date = Instant.now()
            delay(60000L - date.toEpochMilli() % 60000L)
        }
    }
    Box(Modifier.visibility(visible)) { content(date) }
}

@Composable
fun Oscillate(running: Boolean, seconds: Float, modifier: Modifier = Modifier,
    content: @Composable (Float) -> Unit) {
    val visible = remember { mutableStateOf(false) }
    val amount = remember { Animatable(0f) }
    val active = running && visible.value && !still
    LaunchedEffect(active, seconds) {
        if (!active) amount.snapTo(0f)
        while (active) {
            amount.animateTo(if (amount.value > 0) -1f else 1f,
                tween((seconds * 1000).toInt().coerceAtLeast(1), easing = Motion.easeInOut))
        }
    }
    Box(modifier.visibility(visible)) { content(if (active) amount.value else 0f) }
}
