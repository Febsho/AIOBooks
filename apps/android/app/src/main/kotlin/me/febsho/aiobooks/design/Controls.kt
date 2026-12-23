package me.febsho.aiobooks.design

import androidx.compose.foundation.*
import androidx.compose.foundation.gestures.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.*
import androidx.compose.foundation.shape.*
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.*
import androidx.compose.ui.draw.*
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.*
import androidx.compose.ui.platform.*
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.*
import kotlin.math.*

@Composable
fun FormSection(modifier: Modifier = Modifier, header: String? = null, footer: String? = null,
    content: @Composable ColumnScope.() -> Unit) {
    Column(modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 10.dp), Arrangement.spacedBy(7.dp)) {
        if (header != null) Text(header, Modifier.padding(horizontal = 16.dp).semantics { heading() },
            fontWeight = FontWeight.SemiBold, fontSize = 15.sp, color = Theme.secondary)
        Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(22.dp))
            .background(if (LocalReducedTransparency.current) Color(0xff242426) else Color.White.copy(alpha = .075f)),
            content = content)
        if (footer != null) Text(footer, Modifier.padding(horizontal = 16.dp), color = Theme.secondary, fontSize = 13.sp)
    }
}

@Composable
fun FormRow(title: String, modifier: Modifier = Modifier, icon: ImageVector? = null,
    subtitle: String? = null, onClick: (() -> Unit)? = null, chevron: Boolean = onClick != null,
    destructive: Boolean = false, divider: Boolean = true, trailing: @Composable RowScope.() -> Unit = {}) {
    val color = if (destructive) Theme.destructive else Color.White
    Column(modifier) {
        Row(Modifier.fillMaxWidth().then(if (onClick == null) Modifier else Modifier.clickable(role = Role.Button, onClick = onClick))
            .heightIn(min = 48.dp).padding(horizontal = 16.dp, vertical = 5.dp),
            Arrangement.spacedBy(10.dp), Alignment.CenterVertically) {
            if (icon != null) Icon(icon, null, Modifier.size(23.dp), tint = if (destructive) color else LocalAccent.current)
            Column(Modifier.weight(1f)) {
                Text(title, color = color)
                if (subtitle != null) Text(subtitle, color = Theme.secondary, fontSize = 13.sp)
            }
            CompositionLocalProvider(LocalContentColor provides Theme.secondary) { trailing() }
            if (chevron) Icon(Icons.Default.ChevronRight, null, Modifier.size(18.dp), tint = Theme.secondary)
        }
        if (divider) HorizontalDivider(Modifier.padding(start = if (icon == null) 16.dp else 49.dp),
            thickness = .5.dp, color = Color.White.copy(alpha = .17f))
    }
}

@Composable
fun IOSSwitch(checked: Boolean, onCheckedChange: (Boolean) -> Unit, modifier: Modifier = Modifier,
    enabled: Boolean = true, tint: Color = Color(0xff30d158)) {
    val haptic by rememberUpdatedState(rememberHaptic())
    val latest by rememberUpdatedState(onCheckedChange)
    val rtl = LocalLayoutDirection.current == LayoutDirection.Rtl
    var drag by remember { mutableStateOf<Float?>(null) }
    fun change(value: Boolean) {
        if (checked != value) { haptic(Haptic.Selection); latest(value) }
    }
    val t = drag ?: animated(if (checked) 1f else 0f, Motion.snappy(.26f))
    Box(modifier.size(62.dp, 48.dp).alpha(if (enabled) 1f else .45f)
        .toggleable(checked, enabled = enabled, role = Role.Switch, onValueChange = ::change)
        .pointerInput(enabled, checked, rtl) {
            if (enabled) detectHorizontalDragGestures(onDragCancel = { drag = null },
                onDragEnd = { drag?.let { change(it >= .5f) }; drag = null }) { event, _ ->
                drag = (if (rtl) 1 - event.position.x / size.width else event.position.x / size.width).coerceIn(0f, 1f)
                event.consume()
            }
        }, contentAlignment = Alignment.Center) {
        Box(Modifier.size(62.dp, 28.dp).background(lerp(Color(0xff505054), tint, t.coerceIn(0f, 1f)), CircleShape),
            contentAlignment = Alignment.CenterStart) {
            Spacer(Modifier.offset(x = (2 + 22 * t).dp).size(36.dp, 24.dp)
                .shadow(3.dp, CircleShape).background(Color.White, CircleShape))
        }
    }
}

@Composable
fun SegmentedControl(labels: List<String>, selected: Int, onSelect: (Int) -> Unit, modifier: Modifier = Modifier) {
    if (labels.isEmpty()) return
    val feedback by rememberUpdatedState(rememberHaptic())
    val latest by rememberUpdatedState(onSelect)
    var drag by remember { mutableStateOf<Float?>(null) }
    val rtl = LocalLayoutDirection.current == LayoutDirection.Rtl
    val n = labels.size
    fun choose(i: Int) { if (i != selected) { feedback(Haptic.Selection); latest(i) } }
    BoxWithConstraints(modifier.fillMaxWidth().heightIn(min = 48.dp).background(Color(0xff323235), CircleShape)
        .padding(2.dp).selectableGroup().pointerInput(n, rtl, selected) {
            detectHorizontalDragGestures(onDragCancel = { drag = null },
                onDragEnd = { drag?.let { choose(it.roundToInt()) }; drag = null }) { change, _ ->
                val x = if (rtl) size.width - change.position.x else change.position.x
                drag = (x * n / size.width - .5f).coerceIn(0f, n - 1f)
                change.consume()
            }
        }) {
        val width = maxWidth / n
        val x = animated(drag ?: selected.toFloat(), if (drag == null) Motion.snappy(.3f) else androidx.compose.animation.core.snap())
        Box(Modifier.matchParentSize()) {
            Spacer(Modifier.offset(x = width * x).width(width).fillMaxHeight().shadow(3.dp, CircleShape)
                .background(Color(0xff626266), CircleShape))
        }
        Row {
            labels.forEachIndexed { index, label ->
                Box(Modifier.weight(1f).selectable(index == selected, role = Role.Tab) { choose(index) }
                    .heightIn(min = 44.dp).padding(6.dp), contentAlignment = Alignment.Center) {
                    Text(label, fontSize = 13.sp, lineHeight = 17.sp,
                        fontWeight = if (index == selected) FontWeight.SemiBold else FontWeight.Normal)
                }
            }
        }
    }
}

@Composable
fun IOSSlider(value: Float, onValueChange: (Float) -> Unit, modifier: Modifier = Modifier,
    range: ClosedFloatingPointRange<Float> = 0f..1f, steps: Int = 0, enabled: Boolean = true,
    tint: Color = LocalAccent.current, onFinished: () -> Unit = {}) {
    val span = range.endInclusive - range.start
    require(span > 0 && steps >= 0)
    val rtl = LocalLayoutDirection.current == LayoutDirection.Rtl
    val current by rememberUpdatedState(value)
    val update by rememberUpdatedState(onValueChange)
    val finish by rememberUpdatedState(onFinished)
    val feedback by rememberUpdatedState(rememberHaptic())
    var dragging by remember { mutableStateOf(false) }
    fun set(fraction: Float): Boolean {
        val t = fraction.coerceIn(0f, 1f)
        val f = if (steps == 0) t else (t * (steps + 1)).roundToInt().toFloat() / (steps + 1)
        val next = range.start + span * f
        if (!enabled || next == current) return false
        if (steps > 0) feedback(Haptic.Selection)
        update(next)
        return true
    }
    val t = ((value - range.start) / span).coerceIn(0f, 1f)
    val lift = animated(if (dragging) 1f else 0f, Motion.smooth(.18f))
    BoxWithConstraints(modifier.fillMaxWidth().height(48.dp).alpha(if (enabled) 1f else .45f)
        .semantics {
            progressBarRangeInfo = ProgressBarRangeInfo(value.coerceIn(range), range, steps)
            if (!enabled) disabled()
            setProgress { target -> set((target - range.start) / span).also { if (it) finish() } }
        }.pointerInput(range, steps, enabled, rtl) {
            if (!enabled) return@pointerInput
            val radius = 18.dp.toPx()
            fun move(x: Float) {
                val pos = if (rtl) size.width - x else x
                set((pos - radius) / (size.width - 2 * radius).coerceAtLeast(1f))
            }
            awaitEachGesture {
                val down = awaitFirstDown()
                val start = down.position
                try {
                    while (true) {
                        val change = awaitPointerEvent().changes.firstOrNull { it.id == down.id } ?: break
                        if (change.isConsumed) break
                        if (!change.pressed) {
                            change.consume()
                            move(change.position.x)
                            finish()
                            break
                        }
                        val delta = change.position - start
                        if (!dragging && delta.getDistance() < viewConfiguration.touchSlop) continue
                        if (!dragging && abs(delta.y) > abs(delta.x)) break
                        dragging = true
                        change.consume()
                        move(change.position.x)
                    }
                } finally { dragging = false }
            }
        }, contentAlignment = Alignment.CenterStart) {
        val distance = (maxWidth - 36.dp).coerceAtLeast(0.dp) * t
        Box(Modifier.fillMaxWidth().height((5 + lift * 2).dp).clip(CircleShape).background(Color(0xff48484a))) {
            Spacer(Modifier.width(distance + 18.dp).fillMaxHeight().background(tint))
        }
        Spacer(Modifier.offset(x = distance).size(36.dp, 24.dp).scale(1 + .12f * lift)
            .shadow(4.dp, CircleShape).background(Color.White, CircleShape))
    }
}

@Composable
fun SearchField(value: String, onChange: (String) -> Unit, prompt: String, modifier: Modifier = Modifier,
    onSearch: (() -> Unit)? = null) {
    GlassSurface(modifier.fillMaxWidth()) {
        Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).padding(horizontal = 12.dp),
            Arrangement.spacedBy(7.dp), Alignment.CenterVertically) {
            Icon(Icons.Default.Search, null, tint = Theme.secondary)
            BasicTextField(value, onChange, Modifier.weight(1f).semantics { contentDescription = prompt },
                singleLine = true, cursorBrush = SolidColor(LocalAccent.current),
                textStyle = MaterialTheme.typography.bodyLarge.copy(color = Color.White),
                keyboardOptions = androidx.compose.foundation.text.KeyboardOptions(
                    imeAction = androidx.compose.ui.text.input.ImeAction.Search),
                keyboardActions = androidx.compose.foundation.text.KeyboardActions(
                    onSearch = { if (onSearch != null) onSearch() else defaultKeyboardAction(androidx.compose.ui.text.input.ImeAction.Done) }),
                decorationBox = { field -> Box { if (value.isEmpty()) Text(prompt, color = Theme.secondary); field() } })
            if (value.isNotEmpty()) Box(Modifier.size(48.dp).clip(CircleShape).clickable { onChange("") },
                contentAlignment = Alignment.Center) {
                Icon(Icons.Default.Cancel, "Clear", Modifier.size(20.dp), tint = Theme.secondary)
            }
        }
    }
}
