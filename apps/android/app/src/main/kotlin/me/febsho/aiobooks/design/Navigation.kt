package me.febsho.aiobooks.design

import androidx.compose.foundation.*
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.*
import androidx.compose.ui.draw.*
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.nestedscroll.*
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.*
import com.kyant.backdrop.backdrops.layerBackdrop
import com.kyant.backdrop.backdrops.rememberLayerBackdrop
import com.kyant.backdrop.drawBackdrop
import com.kyant.backdrop.effects.lens
import kotlin.math.roundToInt

@Stable
class BarState internal constructor(private val density: Float) : NestedScrollConnection {
    var offset by mutableFloatStateOf(0f)
        private set
    var minimized by mutableStateOf(false)
    private var travel = 0f

    fun update(offsetDp: Float) {
        val delta = offsetDp - offset
        offset = offsetDp.coerceAtLeast(0f)
        travel = if (delta * travel < 0) delta else travel + delta
        if (offset <= 0 || travel < -12) minimized = false
        else if (travel > 24) minimized = true
    }

    override fun onPostScroll(consumed: Offset, available: Offset, source: NestedScrollSource): Offset {
        if (consumed.y != 0f || available.y > 0) {
            update(if (available.y > 0) 0f else offset - consumed.y / density)
        }
        return Offset.Zero
    }
}

@Composable
fun rememberBarState(): BarState {
    val density = LocalDensity.current.density
    return remember(density) { BarState(density) }
}

@Composable
fun TopFade(offset: Float, modifier: Modifier = Modifier, barHeight: Dp = 52.dp) {
    val canvas = LocalCanvasColor.current
    val status = WindowInsets.statusBars.asPaddingValues().calculateTopPadding()
    Spacer(modifier.fillMaxWidth().height(status + barHeight + 24.dp)
        .alpha(((offset - 24) / 32).coerceIn(0f, 1f))
        .background(Brush.verticalGradient(0f to canvas.copy(alpha = .92f),
            .6f to canvas.copy(alpha = .66f), 1f to canvas.copy(alpha = 0f))))
}

@Composable
fun LargeTitleBar(title: String, state: BarState, modifier: Modifier = Modifier,
    leading: @Composable RowScope.() -> Unit = {}, actions: @Composable RowScope.() -> Unit = {}) {
    val offset = state.offset
    val fraction = ((offset - 24) / 32).coerceIn(0f, 1f)
    Box(modifier.fillMaxWidth()) {
        TopFade(offset)
        Column(Modifier.statusBarsPadding()) {
            Box(Modifier.fillMaxWidth().height(52.dp).padding(horizontal = 16.dp), contentAlignment = Alignment.Center) {
                if (fraction > 0) Text(title, Modifier.fillMaxWidth(.52f).alpha(fraction)
                    .semantics { heading() }, textAlign = androidx.compose.ui.text.style.TextAlign.Center,
                    fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Row(Modifier.align(Alignment.CenterStart), Arrangement.spacedBy(6.dp), content = leading)
                GlassSurface(Modifier.align(Alignment.CenterEnd)) {
                    CompositionLocalProvider(LocalInCapsule provides true) {
                        Row(Modifier.padding(horizontal = 4.dp), content = actions)
                    }
                }
            }
            if (title.isNotEmpty() && fraction < 1) {
                Box(Modifier.clipToBounds()) {
                    Text(title, Modifier.padding(horizontal = 20.dp).offset(y = -offset.dp)
                        .alpha(1 - fraction).semantics { heading() }, style = Theme.bookHeading.copy(
                            fontFamily = androidx.compose.ui.text.font.FontFamily.Default))
                }
            }
        }
    }
}

data class GlassTab(val title: String, val icon: ImageVector)
val BookTabs = listOf(GlassTab("Overview", Icons.Default.Home), GlassTab("My Library", Icons.Default.LibraryBooks),
    GlassTab("Discovery", Icons.Default.AutoAwesome), GlassTab("Statistics", Icons.Default.BarChart),
    GlassTab("Search", Icons.Default.Search))

@Composable
fun GlassTabBar(selected: Int, onSelect: (Int) -> Unit, state: BarState, modifier: Modifier = Modifier,
    tabs: List<GlassTab> = BookTabs, accessory: (@Composable (inline: Boolean) -> Unit)? = null) {
    require(tabs.size >= 2 && selected in tabs.indices)
    val collapsed = state.minimized
    val f = animated(if (collapsed) 1f else 0f, Motion.smooth(.38f)).coerceIn(0f, 1f)
    val feedback = rememberHaptic()
    fun select(index: Int) {
        state.minimized = false
        if (selected != index) feedback(Haptic.Selection)
        onSelect(index)
    }
    BoxWithConstraints(modifier.navigationBarsPadding().padding(horizontal = 16.dp, vertical = 8.dp)
        .widthIn(max = 620.dp).fillMaxWidth()) {
        val extra = if (accessory != null) 64.dp * (1 - f) else 0.dp
        val width = maxWidth
        val bar = width * (1 - f) + 56.dp * f
        val height = 64.dp - 8.dp * f
        Spacer(Modifier.height(extra + height))
        if (accessory != null) {
            GlassSurface(Modifier.offset(x = 64.dp * f).width(width - 64.dp * f).height(56.dp)) {
                Box(Modifier.fillMaxSize(), contentAlignment = Alignment.CenterStart) { accessory(f > .5f) }
            }
        }
        GlassSurface(Modifier.offset(y = extra).size(bar, height)) {
            if (f > .5f) {
                Box(Modifier.fillMaxSize().clickable(role = Role.Button) { state.minimized = false },
                    contentAlignment = Alignment.Center) {
                    Icon(tabs[selected].icon, tabs[selected].title, tint = LocalAccent.current)
                }
            } else {
                TabLens(tabs, selected, ::select)
            }
        }
        // Scrolled away, the bar shrinks to the current tab and search stays in reach.
        if (f > 0) GlassSurface(Modifier.align(Alignment.BottomEnd).size(height)
            .graphicsLayer { scaleX = f; scaleY = f; alpha = f }
            .clip(CircleShape).selectable(selected == tabs.lastIndex, role = Role.Tab) { select(tabs.lastIndex) }) {
            Icon(tabs.last().icon, tabs.last().title, Modifier.align(Alignment.Center).size(27.dp),
                tint = if (selected == tabs.lastIndex) LocalAccent.current else Color.White)
        }
    }
}

@Composable
private fun TabLens(tabs: List<GlassTab>, selected: Int, select: (Int) -> Unit) {
    var drag by remember { mutableStateOf<Float?>(null) }
    val latest by rememberUpdatedState(select)
    val feedback by rememberUpdatedState(rememberHaptic())
    val accent = LocalAccent.current
    val n = tabs.size
    val rtl = androidx.compose.ui.platform.LocalLayoutDirection.current == LayoutDirection.Rtl
    BoxWithConstraints(Modifier.fillMaxSize().padding(4.dp).pointerInput(n, rtl) {
        fun index(x: Float): Float {
            val position = if (rtl) size.width - x else x
            return (position * n / size.width - .5f).coerceIn(0f, n - 1f)
        }
        detectHorizontalDragGestures(onDragStart = { drag = index(it.x) },
            onDragEnd = { drag?.let { latest(it.roundToInt()) }; drag = null },
            onDragCancel = { drag = null }) { change, _ ->
            val next = index(change.position.x)
            if (next.roundToInt() != (drag ?: next).roundToInt()) feedback(Haptic.Selection)
            drag = next
            change.consume()
        }
    }) {
        val cell = maxWidth / n
        val position = animated(drag ?: selected.coerceAtMost(n - 1).toFloat(),
            if (drag == null) Motion.snappy(.35f) else androidx.compose.animation.core.snap())
        val lift = animated(if (drag == null) 0f else 1f)
        val icons = rememberLayerBackdrop()
        val opaque = LocalReducedTransparency.current
        val frame = Modifier.offset(x = cell * position).width(cell).fillMaxHeight()
            .graphicsLayer { scaleX = 1 + .08f * lift; scaleY = 1 + .12f * lift }
        val hasSelection = selected < n || drag != null
        if (opaque && hasSelection) Spacer(frame.background(Color(0xff515155), CircleShape))
        Row(Modifier.fillMaxSize().then(if (opaque) Modifier else Modifier.layerBackdrop(icons))) {
            tabs.forEachIndexed { index, tab ->
                val color = if (index == (drag?.let { it.roundToInt() } ?: selected)) accent else Color.White
                Column(Modifier.weight(1f).fillMaxHeight().selectable(selected == index, role = Role.Tab) { select(index) },
                    Arrangement.Center, Alignment.CenterHorizontally) {
                    Icon(tab.icon, null, Modifier.size(24.dp), tint = color)
                    Text(tab.title, color = color, fontSize = 10.sp, lineHeight = 13.sp,
                        fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
            }
        }
        if (!opaque && hasSelection) {
            Spacer(frame.drawBackdrop(icons, shape = { CircleShape }, effects = {
                lens((5 + 6 * lift).dp.toPx(), (2 + 8 * lift).dp.toPx(), depthEffect = true)
            }, onDrawSurface = { drawRect(Color.White.copy(alpha = .11f + .1f * lift)) }))
        }
    }
}

@Composable
fun BookScaffold(title: String, selected: Int, onSelect: (Int) -> Unit,
    modifier: Modifier = Modifier, state: BarState = rememberBarState(),
    accessory: (@Composable (Boolean) -> Unit)? = null,
    leading: @Composable RowScope.() -> Unit = {}, actions: @Composable RowScope.() -> Unit = {},
    content: @Composable (PaddingValues) -> Unit) {
    val top = WindowInsets.statusBars.asPaddingValues().calculateTopPadding()
    val bottom = WindowInsets.navigationBars.asPaddingValues().calculateBottomPadding()
    GlassHost(modifier.fillMaxSize(), content = {
        Box(Modifier.fillMaxSize().nestedScroll(state)) {
            content(PaddingValues(top = top + (if (title.isEmpty()) 52.dp else 108.dp),
                bottom = bottom + (if (accessory == null) 80.dp else 144.dp)))
        }
    }) {
        LargeTitleBar(title, state, leading = leading, actions = actions)
        GlassTabBar(selected, onSelect, state, Modifier.align(Alignment.BottomCenter), accessory = accessory)
    }
}
