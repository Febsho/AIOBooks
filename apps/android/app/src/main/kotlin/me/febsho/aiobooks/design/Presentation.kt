@file:OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class,
    androidx.compose.foundation.ExperimentalFoundationApi::class)

package me.febsho.aiobooks.design

import androidx.compose.animation.core.*
import androidx.compose.foundation.*
import androidx.compose.foundation.gestures.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Check
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.*
import androidx.compose.ui.draw.*
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.*
import androidx.compose.ui.platform.*
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.*
import androidx.compose.ui.window.*
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlin.math.*

data class BookAction(val title: String, val icon: ImageVector? = null, val destructive: Boolean = false,
    val enabled: Boolean = true, val checked: Boolean = false, val section: String? = null,
    val perform: () -> Unit)

@Composable
fun GlassMenuButton(icon: ImageVector, label: String, actions: List<BookAction>, modifier: Modifier = Modifier) {
    var open by remember { mutableStateOf(false) }
    GlassMenu(open, { open = false }, actions, modifier) {
        GlassIconButton(icon, label, { open = true })
    }
}

@Composable
fun GlassContextMenu(actions: List<BookAction>, modifier: Modifier = Modifier, onClick: (() -> Unit)? = null,
    content: @Composable () -> Unit) {
    var open by remember { mutableStateOf(false) }
    GlassMenu(open, { open = false }, actions, modifier) {
        Box(Modifier.clip(RoundedCornerShape(12.dp)).combinedClickable(onLongClick = { open = true }, onClick = { onClick?.invoke() })) { content() }
    }
}

@Composable
fun GlassMenu(expanded: Boolean, onDismiss: () -> Unit, actions: List<BookAction>, modifier: Modifier = Modifier,
    anchor: @Composable () -> Unit) {
    var bounds by remember { mutableStateOf(Rect.Zero) }
    Box(modifier.onGloballyPositioned { bounds = it.boundsInWindow() }) { anchor() }
    if (!expanded || actions.isEmpty() || bounds.isEmpty) return
    val progress = remember { Animatable(0f) }
    val calm = still
    val scope = rememberCoroutineScope()
    var closing by remember { mutableStateOf(false) }
    fun close(action: BookAction? = null) {
        if (closing) return
        closing = true
        scope.launch {
            if (!calm) progress.animateTo(0f, tween(150, easing = Motion.easeInOut))
            onDismiss()
            action?.perform?.invoke()
        }
    }
    LaunchedEffect(calm) {
        if (calm) progress.snapTo(1f) else progress.animateTo(1f, Motion.spring(.34f, .12f))
    }
    Dialog({ close() }, DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) {
        GlassWindow()
        val density = LocalDensity.current
        val insets = WindowInsets.safeDrawing
        val top = insets.getTop(density)
        val bottom = insets.getBottom(density)
        BoxWithConstraints(Modifier.fillMaxSize().pointerInput(Unit) { detectTapGestures { close() } }) {
            val margin = with(density) { 12.dp.toPx() }
            val width = minOf(maxWidth - 24.dp, 268.dp)
            val w = with(density) { width.toPx() }
            val x = (if (bounds.center.x > constraints.maxWidth / 2) bounds.right - w else bounds.left)
                .coerceIn(margin, max(margin, constraints.maxWidth - w - margin))
            var h by remember { mutableIntStateOf(0) }
            val limit = constraints.maxHeight - bottom - margin
            val y = (if (bounds.top + h <= limit) bounds.top else bounds.bottom - h)
                .coerceIn(top + margin, max(top + margin, limit - h))
            val p = progress.value
            GlassSurface(Modifier.absoluteOffset { IntOffset(x.roundToInt(), y.roundToInt()) }
                .width(width).heightIn(max = with(density) { (limit - top - margin).coerceAtLeast(1f).toDp() })
                .onSizeChanged { h = it.height }.graphicsLayer {
                    transformOrigin = TransformOrigin.Center
                    scaleX = p + (1 - p) * min(1f, bounds.width / size.width)
                    scaleY = p + (1 - p) * min(1f, bounds.height / size.height)
                    translationX = (bounds.center.x - x - size.width / 2) * (1 - p)
                    translationY = (bounds.center.y - y - size.height / 2) * (1 - p)
                    alpha = (p * 3).coerceIn(0f, 1f)
                }, RoundedCornerShape(24.dp), Color.Black.copy(alpha = .31f), refract = false) {
                Column(Modifier.verticalScroll(rememberScrollState()).padding(vertical = 6.dp)
                    .alpha(p.coerceIn(0f, 1f))) {
                    actions.forEachIndexed { index, item ->
                        val group = index == 0 || item.section != actions[index - 1].section
                        if (index > 0) HorizontalDivider(thickness = if (group) 5.dp else .5.dp,
                            color = Color.White.copy(alpha = .13f))
                        if (group && item.section != null) Text(item.section, Modifier.padding(14.dp, 6.dp),
                            color = Theme.secondary, style = Theme.caption)
                        val color = if (item.destructive) Theme.destructive else Color.White
                        Row(Modifier.fillMaxWidth().heightIn(min = 46.dp).alpha(if (item.enabled) 1f else .4f)
                            .clickable(enabled = item.enabled, role = Role.Button) { close(item) }
                            .padding(16.dp, 9.dp), Arrangement.spacedBy(8.dp), Alignment.CenterVertically) {
                            if (item.checked) Icon(Icons.Default.Check, null, Modifier.size(17.dp), tint = color)
                            Text(item.title, Modifier.weight(1f), color = color)
                            if (item.icon != null) Icon(item.icon, null, Modifier.size(21.dp), tint = color)
                        }
                    }
                }
            }
        }
    }
}

@Composable
fun BookSheet(onDismiss: () -> Unit, modifier: Modifier = Modifier, medium: Boolean = false,
    clear: Boolean = false, content: @Composable ColumnScope.() -> Unit) {
    val window = LocalBookWindow.current
    val wide = window.wide
    val sheetWidth = if (wide) minOf(FormWidth, window.width - 48.dp) else BottomSheetDefaults.SheetMaxWidth
    val opaque = LocalReducedTransparency.current
    val color = if (clear && !opaque) Color.Transparent else if (opaque) Color(0xff1c1c1e) else Color(0xf21c1c22)
    val shape = RoundedCornerShape(topStart = 32.dp, topEnd = 32.dp)
    val handle: @Composable () -> Unit = {
        GlassWindow()
        Spacer(Modifier.padding(vertical = 7.dp).size(36.dp, 5.dp).background(Theme.secondary, CircleShape))
    }
    if (LocalReducedMotion.current) {
        val dismiss by rememberUpdatedState(onDismiss)
        var half by remember(medium) { mutableStateOf(medium) }
        Dialog(onDismiss, DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) {
            GlassWindow()
            Box(Modifier.fillMaxSize(), contentAlignment = Alignment.BottomCenter) {
                Spacer(Modifier.matchParentSize().pointerInput(Unit) { detectTapGestures { dismiss() } })
                Column(modifier.statusBarsPadding().adaptiveWidth(sheetWidth).fillMaxWidth()
                    .fillMaxHeight(if (half) .5f else if (wide) .92f else 1f)
                    .clip(shape).background(color).navigationBarsPadding().imePadding()
                    .pointerInput(medium, half) {
                        var distance = 0f
                        detectVerticalDragGestures(onDragStart = { distance = 0f }, onDragEnd = {
                            if (distance > 42.dp.toPx()) {
                                if (medium && !half) half = true else dismiss()
                            } else if (distance < -42.dp.toPx()) half = false
                        }) { event, dy -> distance += dy; event.consume() }
                    }) {
                    Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) { handle() }
                    content()
                }
            }
        }
    } else {
        val state = rememberModalBottomSheetState(skipPartiallyExpanded = !medium)
        ModalBottomSheet(onDismissRequest = onDismiss, modifier = modifier, sheetState = state,
            sheetMaxWidth = sheetWidth,
            containerColor = color, contentColor = Color.White, shape = shape, dragHandle = handle, content = content)
    }
}

@Composable
fun BookAlert(title: String, message: String?, onDismiss: () -> Unit,
    actions: List<BookAction> = listOf(BookAction("OK") {}), content: @Composable ColumnScope.() -> Unit = {}) {
    Dialog(onDismiss, DialogProperties(usePlatformDefaultWidth = false)) {
        GlassSurface(Modifier.padding(20.dp).widthIn(max = 320.dp).fillMaxWidth(),
            RoundedCornerShape(32.dp), Color.Black.copy(alpha = .35f)) {
            Column(Modifier.verticalScroll(rememberScrollState()).padding(14.dp),
                Arrangement.spacedBy(10.dp), Alignment.CenterHorizontally) {
                Text(title, Modifier.padding(top = 8.dp).semantics { heading() },
                    fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center)
                if (message != null) Text(message, textAlign = TextAlign.Center, fontSize = 14.sp, lineHeight = 19.sp)
                content()
                @Composable fun button(item: BookAction, modifier: Modifier) {
                    GlassButton({ onDismiss(); item.perform() }, modifier, enabled = item.enabled,
                        tint = if (item.destructive) Theme.destructive else LocalAccent.current) { Text(item.title) }
                }
                if (actions.size == 2 && actions.all { it.title.length <= 12 }) {
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        actions.forEach { button(it, Modifier.weight(1f)) }
                    }
                } else actions.forEach { button(it, Modifier.fillMaxWidth()) }
            }
        }
    }
}

@Composable
fun ConfirmationDialog(title: String, message: String?, actions: List<BookAction>, onDismiss: () -> Unit) {
    val dismiss by rememberUpdatedState(onDismiss)
    Dialog(onDismiss, DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) {
        Box(Modifier.fillMaxSize(),
            contentAlignment = if (LocalBookWindow.current.wide) Alignment.Center else Alignment.BottomCenter) {
            Spacer(Modifier.matchParentSize().pointerInput(Unit) { detectTapGestures { dismiss() } })
            Column(Modifier.safeDrawingPadding().padding(12.dp).widthIn(max = 480.dp)
                .verticalScroll(rememberScrollState()), Arrangement.spacedBy(8.dp)) {
                GlassSurface(Modifier.fillMaxWidth(), RoundedCornerShape(28.dp), Color.Black.copy(alpha = .3f)) {
                    Column(Modifier.fillMaxWidth().padding(vertical = 12.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                        Text(title, Modifier.padding(12.dp, 4.dp), fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center)
                        if (message != null) Text(message, Modifier.padding(16.dp, 6.dp), fontSize = 14.sp,
                            color = Theme.secondary, textAlign = TextAlign.Center)
                        actions.forEach { item ->
                            HorizontalDivider(color = Color.White.copy(alpha = .16f))
                            Text(item.title, Modifier.fillMaxWidth().clickable(enabled = item.enabled) {
                                onDismiss()
                                item.perform()
                            }.padding(14.dp).alpha(if (item.enabled) 1f else .45f), textAlign = TextAlign.Center,
                                color = if (item.destructive) Theme.destructive else LocalAccent.current)
                        }
                    }
                }
                GlassButton(onDismiss, Modifier.fillMaxWidth(), padding = PaddingValues(16.dp)) { Text("Cancel") }
            }
        }
    }
}

@Composable
fun BookToast(message: String?, onDismiss: () -> Unit, modifier: Modifier = Modifier) {
    if (message == null) return
    val dismiss by rememberUpdatedState(onDismiss)
    LaunchedEffect(message) { delay(3000); dismiss() }
    Box(modifier.fillMaxWidth().statusBarsPadding().padding(16.dp), contentAlignment = Alignment.TopCenter) {
        GlassSurface {
            Text(message, Modifier.padding(16.dp).semantics { liveRegion = LiveRegionMode.Polite }, style = Theme.bookCaption)
        }
    }
}

@Composable
fun SwipeActions(actions: List<BookAction>, modifier: Modifier = Modifier, fullSwipe: Boolean = true,
    content: @Composable () -> Unit) {
    if (actions.isEmpty()) { Box(modifier) { content() }; return }
    val rtl = LocalLayoutDirection.current == LayoutDirection.Rtl
    val feedback by rememberUpdatedState(rememberHaptic())
    val latest by rememberUpdatedState(actions)
    var open by remember { mutableStateOf(false) }
    var drag by remember { mutableStateOf<Float?>(null) }
    BoxWithConstraints(modifier.fillMaxWidth().clipToBounds().semantics {
        customActions = actions.filter { it.enabled }.map { CustomAccessibilityAction(it.title) { it.perform(); true } }
    }) {
        val widthPx = constraints.maxWidth.toFloat()
        val reveal = min(widthPx * .8f, with(LocalDensity.current) { 80.dp.toPx() * actions.size })
        val target = drag ?: if (open) reveal else 0f
        val x = animated(target, if (drag == null) Motion.snappy(.32f) else snap())
        val commit = fullSwipe && drag != null && x > widthPx * .68f && x > reveal && actions.first().enabled
        LaunchedEffect(commit) { if (commit) feedback(Haptic.Impact) }
        if (x > 0) Box(Modifier.matchParentSize(), contentAlignment = Alignment.CenterEnd) {
            Row(Modifier.width(with(LocalDensity.current) { x.toDp() }).fillMaxHeight()) {
                (if (commit) actions.take(1) else actions.reversed()).forEach { action ->
                    Column(Modifier.weight(1f).fillMaxHeight()
                        .background(if (action.destructive) Theme.destructive else Color(0xff007aff))
                        .clickable(enabled = action.enabled) { open = false; action.perform() },
                        Arrangement.Center, Alignment.CenterHorizontally) {
                        if (action.icon != null) Icon(action.icon, null)
                        Text(action.title, style = Theme.caption, maxLines = 1)
                    }
                }
            }
        }
        Box(Modifier.fillMaxWidth().offset { IntOffset(-x.roundToInt(), 0) }
            .pointerInput(widthPx, rtl, reveal, fullSwipe) {
                detectHorizontalDragGestures(onDragCancel = { drag = null },
                    onDragEnd = {
                        val amount = drag ?: 0f
                        val perform = fullSwipe && amount > widthPx * .68f && amount > reveal && latest.first().enabled
                        open = !perform && amount > reveal / 2
                        drag = null
                        if (perform) latest.first().perform()
                    }) { change, dx ->
                    drag = ((drag ?: if (open) reveal else 0f) + if (rtl) dx else -dx).coerceIn(0f, widthPx)
                    change.consume()
                }
            }) {
            content()
            if (open) Box(Modifier.matchParentSize().clickable { open = false })
        }
    }
}
