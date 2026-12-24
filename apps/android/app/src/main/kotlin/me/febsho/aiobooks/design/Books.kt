@file:OptIn(androidx.compose.animation.ExperimentalSharedTransitionApi::class,
    androidx.compose.foundation.ExperimentalFoundationApi::class)

package me.febsho.aiobooks.design

import androidx.compose.animation.*
import androidx.compose.animation.core.*
import androidx.compose.foundation.*
import androidx.compose.foundation.gestures.snapping.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.*
import androidx.compose.foundation.pager.*
import androidx.compose.foundation.shape.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.*
import androidx.compose.ui.draw.*
import androidx.compose.ui.graphics.*
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.layout.boundsInRoot
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.font.*
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.*
import kotlin.math.abs

private val LocalZoom = compositionLocalOf<SharedTransitionScope?> { null }
private val LocalDestination = compositionLocalOf<AnimatedVisibilityScope?> { null }

internal class CoverLocations {
    private val bounds = mutableMapOf<String, Pair<Any, Rect>>()
    operator fun get(source: String) = bounds[source]?.second
    fun place(source: String, owner: Any, rect: Rect) {
        if (!rect.isEmpty) bounds[source] = owner to rect
    }
    fun remove(source: String, owner: Any) {
        if (bounds[source]?.first === owner) bounds.remove(source)
    }
}

internal val LocalCoverLocations = compositionLocalOf<CoverLocations?> { null }

@Composable
private fun Modifier.trackCover(source: String?): Modifier {
    val registry = LocalCoverLocations.current
    if (source == null || registry == null) return this
    val owner = remember(source) { Any() }
    DisposableEffect(registry, source, owner) {
        onDispose { registry.remove(source, owner) }
    }
    return this.onGloballyPositioned { registry.place(source, owner, it.boundsInRoot()) }
}

@Composable
fun CoverTransitions(modifier: Modifier = Modifier, content: @Composable () -> Unit) {
    val locations = remember { CoverLocations() }
    SharedTransitionLayout(modifier) {
        CompositionLocalProvider(LocalZoom provides this, LocalCoverLocations provides locations, content = content)
    }
}

@Composable
fun CoverDestination(scope: AnimatedVisibilityScope, content: @Composable () -> Unit) =
    CompositionLocalProvider(LocalDestination provides scope, content = content)

@Composable
fun Modifier.bookZoom(source: String?, scope: AnimatedVisibilityScope? = LocalDestination.current): Modifier {
    val zoom = LocalZoom.current
    if (source == null || scope == null || zoom == null || LocalReducedMotion.current) return this
    return with(zoom) {
        this@bookZoom.sharedBounds(rememberSharedContentState(source), scope,
            boundsTransform = { _, _ -> Motion.spring(.5f, .08f) })
    }
}

@Composable
fun CoverView(title: String, author: String, kind: String, image: ImageBitmap?,
    modifier: Modifier = Modifier, source: String? = null, natural: Boolean = false,
    illuminate: Boolean = false, colors: List<Color> = emptyList(), ratioOverride: Float? = null) {
    val audio = kind.equals("audio", true)
    val ratio = ratioOverride ?: if (audio) 1f else .68f
    val hue = remember(title) { title.encodeToByteArray().fold(0) { n, b -> (31 * n + (b.toInt() and 255)) % 360 }.toFloat() }
    val shape = RoundedCornerShape(10.dp)
    val visible = remember { mutableStateOf(false) }
    if (illuminate && visible.value && !LocalReducedTransparency.current) {
        ArtworkLight(if (colors.isEmpty()) rememberArtworkColors(image) else colors)
    }
    val frame = if (natural) Modifier.aspectRatio(if (audio) 1f else .65f) else Modifier
    val artRatio = if (natural && image != null) image.width.toFloat() / image.height else ratio
    Box(modifier.then(frame).visibility(visible).clearAndSetSemantics { contentDescription = "$title, $author" },
        contentAlignment = Alignment.TopCenter) {
        Box(Modifier.aspectRatio(artRatio).trackCover(source).bookZoom(source).shadow(3.dp, shape).clip(shape)
            .background(Brush.linearGradient(listOf(Color.hsv(hue, .55f, .62f), Color.hsv(hue, .78f, .21f))))
            .border(1.dp, Color.White.copy(alpha = .15f), shape), contentAlignment = Alignment.Center) {
            Crossfade(image, animationSpec = tween(if (still || !visible.value) 0 else 220, easing = Motion.easeOut),
                label = "Jacket") { bitmap ->
                if (bitmap != null) Image(bitmap, null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
                else Column(Modifier.fillMaxSize().padding(8.dp), Arrangement.spacedBy(8.dp, Alignment.CenterVertically),
                    Alignment.CenterHorizontally) {
                    Text(title, color = Color.White, fontWeight = FontWeight.SemiBold, fontFamily = FontFamily.Serif,
                        maxLines = 4, textAlign = TextAlign.Center,
                        autoSize = androidx.compose.foundation.text.TextAutoSize.StepBased(9.35.sp, 17.sp))
                    Spacer(Modifier.size(24.dp, 2.dp).background(Color.White, CircleShape))
                    Text(author, color = Color.White, maxLines = 2, textAlign = TextAlign.Center,
                        autoSize = androidx.compose.foundation.text.TextAutoSize.StepBased(6.6.sp, 12.sp))
                }
            }
        }
    }
}

@Composable
fun <T> BookDeck(items: List<T>, key: (T) -> String, modifier: Modifier = Modifier,
    card: @Composable (T, Boolean) -> Unit) {
    if (items.isEmpty()) return
    val ids = items.map(key)
    val pager = rememberPagerState { items.size }
    val current = ids.getOrElse(pager.currentPage) { ids.first() }
    val visible = remember { mutableStateOf(true) }
    val calm = still || !visible.value
    val feedback = rememberHaptic()
    var previous by remember { mutableStateOf(current) }
    LaunchedEffect(current) {
        if (!calm && previous != current) feedback(Haptic.Selection)
        previous = current
    }
    Column(modifier.visibility(visible), Arrangement.spacedBy(10.dp), Alignment.CenterHorizontally) {
        HorizontalPager(pager, Modifier.fillMaxWidth().padding(vertical = 6.dp),
            pageSpacing = 12.dp, key = { ids[it] }) { page ->
            Box(Modifier.fillMaxWidth().graphicsLayer {
                val t = if (calm) 0f else (page - pager.currentPage - pager.currentPageOffsetFraction).coerceIn(-1f, 1f)
                scaleX = 1 - abs(t) * .12f
                scaleY = scaleX
                rotationY = -18 * t
                rotationZ = 3 * t
                alpha = 1 - abs(t) * .28f
                cameraDistance = size.maxDimension * 2
            }, contentAlignment = Alignment.Center) {
                PauseEffects(!visible.value || pager.currentPage != page) { card(items[page], ids[page] == current) }
            }
        }
        if (ids.size > 1) Row(horizontalArrangement = Arrangement.spacedBy(5.dp)) {
            ids.forEach { id ->
                val selected = id == current
                val width = if (selected) 22f else 6f
                val color = if (selected) LocalAccent.current else Theme.secondary.copy(alpha = Theme.secondary.alpha * .35f)
                Spacer(Modifier.size((if (calm) width else animated(width)).dp, 6.dp)
                    .background(if (calm) color else animateColorAsState(color, Motion.snappy(), label = "Page").value, CircleShape))
            }
        }
    }
}

@Composable
fun <T> Shelf(title: String, items: List<T>, id: (T) -> Any, modifier: Modifier = Modifier,
    viewAll: (() -> Unit)? = null, tile: @Composable (T) -> Unit) {
    val state = rememberLazyListState()
    val calm = still
    Column(modifier, Arrangement.spacedBy(8.dp)) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp), verticalAlignment = Alignment.CenterVertically) {
            Text(title, Modifier.weight(1f).semantics { heading() }, style = Theme.shelfHeading)
            if (viewAll != null) GlassButton(viewAll) { Text("View all · ${items.size}") }
        }
        LazyRow(state = state, horizontalArrangement = Arrangement.spacedBy(16.dp),
            contentPadding = PaddingValues(horizontal = 16.dp),
            flingBehavior = rememberSnapFlingBehavior(state, SnapPosition.Start)) {
            itemsIndexed(items, key = { _, item -> id(item) }) { index, item ->
                Box(Modifier.graphicsLayer {
                    if (!calm) {
                        val layout = state.layoutInfo
                        val cell = layout.visibleItemsInfo.firstOrNull { it.index == index }
                        if (cell != null && cell.size > 0) {
                            val clipped = maxOf(layout.viewportStartOffset - cell.offset,
                                cell.offset + cell.size - layout.viewportEndOffset, 0)
                            val t = (clipped.toFloat() / cell.size).coerceAtMost(1f)
                            scaleX = 1 - .06f * t
                            scaleY = scaleX
                            alpha = 1 - .2f * t
                        }
                    }
                }) { tile(item) }
            }
        }
    }
}
