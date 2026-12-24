package me.febsho.aiobooks.feature.home

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.spring
import androidx.compose.foundation.gestures.Orientation
import androidx.compose.foundation.gestures.draggable
import androidx.compose.foundation.gestures.rememberDraggableState
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.layout.layout
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.launch
import me.febsho.aiobooks.core.AppModel
import me.febsho.aiobooks.core.Cover
import me.febsho.aiobooks.design.*
import me.febsho.aiobooks.kit.LibraryItem
import kotlin.math.IEEErem
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.roundToInt
import kotlin.math.sin

/** Index of the front cover for a continuous ring angle measured in covers. */
fun ringFront(position: Float, count: Int): Int = if (count == 0) 0 else position.roundToInt().mod(count)

/** Covers on a turning ring, the counterpart of CoverRing on iOS. */
@Composable
fun CoverRing(model: AppModel, items: List<LibraryItem>, position: Animatable<Float, *>, open: (LibraryItem, String) -> Unit) {
    val count = items.size
    val scope = rememberCoroutineScope()
    val still = LocalReducedMotion.current
    val side = LocalBookWindow.current.coverSize(230.dp)
    val spacing = with(LocalDensity.current) { (side * .7f).toPx() }
    val front by remember(count) { derivedStateOf { ringFront(position.value, count) } }
    val feedback = rememberHaptic()
    var last by remember { mutableIntStateOf(front) }
    LaunchedEffect(front) { if (last != front) feedback(Haptic.Selection); last = front }
    var start by remember { mutableFloatStateOf(0f) }
    fun move(target: Float) {
        scope.launch {
            if (still) position.snapTo(target) else position.animateTo(target, spring(dampingRatio = .78f, stiffness = 170f))
        }
    }
    val drag = rememberDraggableState { delta -> scope.launch { position.snapTo(position.value - delta / spacing) } }
    val item = items[front]
    Box(Modifier.fillMaxWidth().height(side + 24.dp)
        .draggable(drag, Orientation.Horizontal, enabled = count > 1,
            onDragStarted = { start = position.value },
            onDragStopped = { velocity ->
                val base = start.roundToInt()
                move((position.value - velocity * .18f / spacing).roundToInt().coerceIn(base - 2, base + 2).toFloat())
            })
        .clearAndSetSemantics {
            contentDescription = "${item.title}, ${item.author}"
            stateDescription = "${front + 1} of $count"
            onClick { open(item, "overview/hero/${item.id}"); true }
            if (count > 1) customActions = listOf(
                CustomAccessibilityAction("Next title") { move(position.value.roundToInt() + 1f); true },
                CustomAccessibilityAction("Previous title") { move(position.value.roundToInt() - 1f); true })
        }, contentAlignment = Alignment.Center) {
        items.forEachIndexed { index, book ->
            key(book.id) {
                fun turn() = (index - position.value.toDouble()).IEEErem(count.toDouble())
                val source = "overview/hero/${book.id}"
                Box(Modifier.layout { measurable, constraints ->
                    val placeable = measurable.measure(constraints)
                    layout(placeable.width, placeable.height) {
                        val angle = turn() / count * 2 * PI
                        val depth = ((cos(angle) + 1) / 2).toFloat()
                        // With two titles the back cover would hide exactly behind the front one.
                        val shift = if (count == 2) (1 - cos(angle)) * .25 else 0.0
                        placeable.placeWithLayer(0, 0, zIndex = depth) {
                            scaleX = .5f + .5f * depth
                            scaleY = scaleX
                            translationX = ((sin(angle) + shift) * placeable.width * .56).toFloat()
                            translationY = (1 - depth) * -6 * density
                            if (!still) {
                                rotationY = (sin(angle) * 28).toFloat()
                                rotationZ = (sin(angle) * 7).toFloat()
                            }
                            cameraDistance = 14f
                            compositingStrategy = CompositingStrategy.Offscreen
                        }
                    }
                }.drawWithContent {
                    drawContent()
                    val depth = ((cos(turn() / count * 2 * PI) + 1) / 2).toFloat()
                    drawRect(Color.Black.copy(alpha = ((1 - depth) * .45f).coerceIn(0f, 1f)), blendMode = BlendMode.SrcAtop)
                }.clickable(remember { MutableInteractionSource() }, null) {
                    if (index == front) open(book, source)
                    else move(position.value.roundToInt() + turn().roundToInt().toFloat())
                }) {
                    model.Cover(book.cover, book.title, book.author, book.kind, Modifier.size(side), source,
                        illuminate = index == front, pixelLimit = 1000)
                }
            }
        }
    }
}

/** The same turning circle for any covers, for example those of the random picker. */
@Composable
fun TurningRing(count: Int, side: androidx.compose.ui.unit.Dp, position: Animatable<Float, *>, modifier: Modifier = Modifier,
    cover: @Composable (Int) -> Unit) {
    Box(modifier.fillMaxWidth().height(side + 24.dp), contentAlignment = Alignment.Center) {
        repeat(count) { index ->
            fun angle() = (index - position.value.toDouble()).IEEErem(count.toDouble()) / count * 2 * PI
            fun depth() = ((cos(angle()) + 1) / 2).toFloat()
            Box(Modifier.layout { measurable, constraints ->
                val placeable = measurable.measure(constraints)
                layout(placeable.width, placeable.height) {
                    val angle = angle()
                    val depth = depth()
                    val shift = if (count == 2) (1 - cos(angle)) * .25 else 0.0
                    placeable.placeWithLayer(0, 0, zIndex = depth) {
                        scaleX = .5f + .5f * depth
                        scaleY = scaleX
                        translationX = ((sin(angle) + shift) * placeable.width * .62).toFloat()
                        translationY = (1 - depth) * -6 * density
                        rotationY = (sin(angle) * 28).toFloat()
                        rotationZ = (sin(angle) * 7).toFloat()
                        cameraDistance = 14f
                        compositingStrategy = CompositingStrategy.Offscreen
                    }
                }
            }.drawWithContent {
                drawContent()
                drawRect(Color.Black.copy(alpha = ((1 - depth()) * .45f).coerceIn(0f, 1f)), blendMode = BlendMode.SrcAtop)
            }.size(side), contentAlignment = Alignment.Center) { cover(index) }
        }
    }
}
