package me.febsho.aiobooks.feature.library

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.foundation.background
import androidx.compose.ui.draw.clip
import androidx.compose.foundation.shape.RoundedCornerShape
import kotlinx.coroutines.delay
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.scale
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.ui.draw.blur
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import me.febsho.aiobooks.core.*
import me.febsho.aiobooks.design.*
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import me.febsho.aiobooks.kit.BookChapters
import me.febsho.aiobooks.feature.club.*
import me.febsho.aiobooks.kit.*
import me.febsho.aiobooks.shell.*

@Composable
fun MiniPlayer(model: AppModel, inline: Boolean) {
    val playback = model.playback
    val item = playback.accessory ?: return
    val audio = item.kind == BookKind.audio
    var menu by remember { mutableStateOf(false) }
    if (menu) BookSheet({ menu = false }, medium = true) {
        FormRow(if (audio) "Stop and close" else "Close book", chevron = false, onClick = {
            menu = false
            if (audio) playback.stop() else playback.reading = null
        })
    }
    val source = "mini-player/${item.id}"
    Row(Modifier.fillMaxWidth().combinedClickable(onLongClick = { menu = true }) {
        if (audio) model.router.media = MediaPresentation(item, source) else model.open(item, source)
    }.padding(horizontal = 14.dp, vertical = 4.dp), verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        model.Cover(item.cover, item.title, item.author, item.kind, Modifier.width(30.dp), source)
        Column(Modifier.weight(1f)) {
            Text(item.title, style = Theme.bookCaption, maxLines = 1, overflow = TextOverflow.Ellipsis)
            if (!inline) Secondary(if (audio) playback.title(playback.index) else "Page ${playback.readPage + 1}", lines = 1)
        }
        if (audio) {
            Icon(if (playback.playing) Icons.Default.Pause else Icons.Default.PlayArrow,
                if (playback.playing) "Pause" else "Play", Modifier.size(32.dp).clickable { playback.toggle() })
            if (!inline) Icon(Icons.Default.FastForward, "Skip forward",
                Modifier.size(28.dp).clickable { playback.seekBy(playback.skip.toDouble()) })
        }
    }
}

/** Thick-on-touch progress rail with a gap at every chapter start. */
@Composable
private fun PlayerRail(value: Float, label: String, onChange: (Float) -> Unit, onDone: () -> Unit,
                       modifier: Modifier = Modifier, gaps: List<Float> = emptyList()) {
    var dragging by remember { mutableStateOf(false) }
    val height by animateFloatAsState(if (dragging) 10f else 4f, Motion.smooth(.18f), label = "rail")
    val change by rememberUpdatedState(onChange)
    val done by rememberUpdatedState(onDone)
    Canvas(modifier.height(32.dp).semantics { contentDescription = label }.pointerInput(Unit) {
        awaitEachGesture {
            val down = awaitFirstDown()
            dragging = true
            change((down.position.x / size.width).coerceIn(0f, 1f))
            while (true) {
                val point = awaitPointerEvent().changes.firstOrNull() ?: break
                if (!point.pressed) break
                point.consume()
                change((point.position.x / size.width).coerceIn(0f, 1f))
            }
            dragging = false
            done()
        }
    }) {
        val thick = height.dp.toPx()
        val top = (size.height - thick) / 2
        val cuts = mutableListOf<Float>()
        var last = 0f
        for (gap in gaps) {
            val x = size.width * gap
            if (x - last >= 4.dp.toPx() && size.width - x >= 4.dp.toPx()) { cuts += x; last = x }
        }
        val edges = listOf(0f) + cuts + size.width
        for (i in 0 until edges.lastIndex) {
            val from = if (i == 0) 0f else edges[i] + 1.dp.toPx()
            val to = if (i == edges.lastIndex - 1) size.width else edges[i + 1] - 1.dp.toPx()
            drawRoundRect(Color.White.copy(alpha = .24f), Offset(from, top), Size(to - from, thick), CornerRadius(thick / 2))
            val filled = minOf(to, size.width * value) - from
            if (filled > 0) drawRoundRect(Color.White.copy(alpha = .85f), Offset(from, top), Size(filled, thick), CornerRadius(thick / 2))
        }
    }
}

@Composable
private fun Symbol(icon: ImageVector, label: String, size: Int = 28, enabled: Boolean = true, onClick: () -> Unit) {
    Box(Modifier.size(maxOf(48, size + 12).dp).clip(CircleShape).clickable(enabled = enabled, onClick = onClick),
        contentAlignment = Alignment.Center) {
        Icon(icon, label, Modifier.size(size.dp), tint = Color.White.copy(alpha = if (enabled) 1f else .35f))
    }
}

@Composable
fun AudioPlayerView(model: AppModel, item: LibraryItem, coverVisible: Boolean = true) {
    val p = model.playback
    var chapters by remember { mutableStateOf(false) }
    var details by remember { mutableStateOf(false) }
    var club by remember { mutableStateOf(false) }
    val sleep = p.revision.let { p.state.sleepTimer }
    val timeline = p.revision.let { p.state.timeline }
    val length = (timeline?.duration ?: p.duration)
    val elapsed = minOf(length, timeline?.elapsed(p.location) ?: p.location.seconds)
    val art = if (LocalReducedMotion.current) 1f else animated(if (p.playing) 1f else .92f, Motion.smooth(.28f))
    val menu = listOf(model.finishAction(item), BookAction("Book club", Icons.Default.Group) { club = true },
        BookAction("Book details", Icons.Default.Info) { details = true },
        BookAction("Skip silence", checked = p.skipSilence) { p.changeSkipSilence(!p.skipSilence) }) + model.downloadActions(item) +
        (if (p.sections > 1) listOf(
            BookAction("Chapters", Icons.Default.FormatListBulleted) { chapters = true },
            BookAction("Previous chapter", Icons.Default.SkipPrevious, enabled = p.index > 0) { p.jump(p.index - 1) },
            BookAction("Next chapter", Icons.Default.SkipNext, enabled = p.index + 1 < p.sections) { p.jump(p.index + 1) },
        ) else emptyList()) +
        BookAction("Stop and close", Icons.Default.Stop, destructive = true) { p.stop(); model.router.media = null }

    GlassHost(Modifier.fillMaxSize().background(Color(0xff242424)), content = {
        model.Cover(item.cover, item.title, item.author, item.kind,
            Modifier.fillMaxSize().scale(2.6f).blur(65.dp), pixelLimit = 200)
        Box(Modifier.fillMaxSize().background(Color.Black.copy(alpha = .52f)))
    }) {
        BoxWithConstraints(Modifier.fillMaxSize().statusBarsPadding().navigationBarsPadding()) {
            val width = minOf(460.dp, maxWidth - 56.dp, maxOf(132.dp, maxHeight - 448.dp))
            Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(horizontal = 28.dp, vertical = 8.dp),
                horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(14.dp)) {
                Box(Modifier.width(48.dp).height(48.dp).clip(CircleShape).clickable { model.router.media = null }, contentAlignment = Alignment.Center) {
                    Icon(Icons.Default.KeyboardArrowDown, "Minimize", tint = Color.White)
                }
                p.recovery?.let { offer ->
                    Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(18.dp)).background(Color.White.copy(alpha = .09f)).padding(16.dp),
                        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        Text("☾  I fell asleep", style = Theme.bookCaption)
                        GlassButton({ p.recover() }, prominent = true) {
                            Text(if (offer.automatic == true) "Back to your last action" else "Back to where you set the timer")
                        }
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            listOf(5, 10, 15).forEach { minutes -> GlassButton({ p.recover(minutes) }) { Text("−$minutes min") } }
                        }
                        Text("Keep current position", Modifier.clickable { p.dismissRecovery() }.padding(10.dp))
                    }
                }
                model.Cover(item.cover, item.title, item.author, item.kind,
                    Modifier.width(width).scale(art).then(if (coverVisible) Modifier else Modifier.graphicsLayer { alpha = 0f }), illuminate = true, pixelLimit = 1200)
                Row(Modifier.fillMaxWidth().padding(top = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Text(item.title, style = Theme.shelfHeading, maxLines = 2)
                        Secondary(item.author, lines = 1)
                    }
                    GlassMenuButton(Icons.Default.MoreHoriz, "Player options", menu)
                }
                Column {
                    val entries = (0 until p.sections).map { i ->
                        val chapter = p.section(i)
                        TimelineEntry(p.title(i), if (timeline != null && length > 0) chapter?.let { (it.start / length).toFloat() } else null,
                            current = i == p.index, detail = chapter?.let { clock(it.start) }) { p.jump(i) }
                    }
                    MediaTimeline(model, item, p.title(p.index), (elapsed / maxOf(.001, length)).toFloat(), entries,
                        { bookmark ->
                            val location = PlaybackLocation(bookmark.file, bookmark.page.toDouble())
                            if (timeline != null) (timeline.elapsed(location) / length).toFloat()
                            else if (bookmark.file == p.location.file && length > 0) (bookmark.page / length).toFloat() else null
                        },
                        { Bookmark(item = item.id, file = p.location.file, page = p.location.seconds.toInt(),
                            count = p.duration.toInt().coerceAtLeast(0), label = "${p.title(p.index)} · ${clock(p.location.seconds)}") },
                        { p.seek(PlaybackLocation(it.file, it.page.toDouble())) },
                        { p.seek(timeline?.location(it * length) ?: PlaybackLocation(p.location.file, it * length)) })
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                        Secondary(clock(elapsed))
                        Secondary("−" + clock(length - elapsed))
                    }
                    if (p.sections > 1) Row(verticalAlignment = Alignment.CenterVertically) {
                        Symbol(Icons.Default.SkipPrevious, "Previous chapter", 20, p.index > 0) { p.jump(p.index - 1) }
                        Row(Modifier.weight(1f).clickable { chapters = true }.padding(12.dp), horizontalArrangement = Arrangement.Center) {
                            Text(p.title(p.index), maxLines = 1, overflow = TextOverflow.Ellipsis)
                            Icon(Icons.Default.ExpandMore, "Show chapters", Modifier.size(18.dp))
                        }
                        Symbol(Icons.Default.SkipNext, "Next chapter", 20, p.index + 1 < p.sections) { p.jump(p.index + 1) }
                    }
                }
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceEvenly, verticalAlignment = Alignment.CenterVertically) {
                    Symbol(Icons.Default.Replay, "Back ${p.skip} seconds", 40) { p.seekBy(-p.skip.toDouble()) }
                    Symbol(if (p.playing) Icons.Default.Pause else Icons.Default.PlayArrow, if (p.playing) "Pause" else "Play", 64) { p.toggle() }
                    Symbol(ForwardArrow, "Forward ${p.skip} seconds", 40) { p.seekBy(p.skip.toDouble()) }
                }
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    Icon(Icons.Default.VolumeMute, null, Modifier.size(16.dp), tint = Theme.secondary)
                    PlayerRail(p.volume, "Volume", { p.volume(it) }, {}, Modifier.weight(1f))
                    Icon(Icons.Default.VolumeUp, null, Modifier.size(16.dp), tint = Theme.secondary)
                }
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceEvenly) {
                    GlassMenuButton(Icons.Default.Speed, "Playback speed", PlayerState.speeds.map { rate ->
                        BookAction("$rate×", checked = rate == p.speed) { p.speed(rate) }
                    })
                    Column(horizontalAlignment = Alignment.CenterHorizontally) {
                        GlassMenuButton(if (sleep == PlayerState.SleepTimer.off) Icons.Default.Bedtime else Icons.Default.BedtimeOff,
                            "Sleep timer", listOf("Off" to 0, "10 min" to 10, "15 min" to 15, "20 min" to 20, "30 min" to 30, "45 min" to 45, "60 min" to 60,
                                "End of chapter" to -1).map { (label, minutes) -> BookAction(label) { p.sleep(minutes) } })
                        if (sleep != PlayerState.SleepTimer.off) Text(
                            "${clock(p.timer.toDouble())} · Extend", Modifier.clickable { p.extendSleep() }.padding(6.dp),
                            style = Theme.caption, color = LocalAccent.current)

                    }
                    if (p.sections > 1) GlassIconButton(Icons.Default.FormatListBulleted, "Chapters", { chapters = true })
                }
                p.nextTitle?.let { next ->
                    FormRow("Next in series", subtitle = next.title, icon = Icons.Default.SkipNext, onClick = p::openNext)
                }
                SwitchFormatButton(model, item)
                if (p.status.isNotEmpty()) Secondary(p.status)
                model.downloadErrors[item.id]?.let { Secondary(it) }
            }
        }
    }
    if (club) ClubSheet(model, item.club,
        p.state.progress(p.location, p.duration).done to "${p.title(p.index)} · ${clock(p.location.seconds)}") { club = false }
    if (details) BookDetails(model, item) { details = false }
    if (chapters) ChapterList(model, item) { chapters = false }
}

@Composable
private fun ChapterList(model: AppModel, item: LibraryItem, onDismiss: () -> Unit) {
    val p = model.playback
    var choosing by remember { mutableStateOf(false) }
    val list = rememberLazyListState(maxOf(0, p.index - 3))
    BookSheet(onDismiss) {
        Column(Modifier.padding(horizontal = 20.dp)) {
            Heading("Chapters")
            if (p.chapterSource.isNotEmpty()) Secondary(p.chapterSource)
            if (p.state.timeline != null) Text("Choose edition…", Modifier.clickable { choosing = true }.padding(vertical = 10.dp),
                color = LocalAccent.current)
        }
        LazyColumn(state = list) {
            items(p.sections) { i ->
                val chapter = p.state.timeline?.chapters?.getOrNull(i)
                val length = p.state.section(i, if (i == p.index) p.duration else 0.0)?.duration ?: 0.0
                FormRow(p.title(i), subtitle = chapter?.let { clock(it.start) }, chevron = false,
                    onClick = { p.jump(i); onDismiss() }) {
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        if (length > 0) Secondary(clock(length))
                        if (i == p.index) Icon(Icons.Default.GraphicEq, "Current")
                    }
                }
            }
        }
    }
    if (choosing) EditionPicker(model, item) { choosing = false }
}

/** Lets the listener pick the edition whose chapter names should be used. */
@Composable
private fun EditionPicker(model: AppModel, item: LibraryItem, onDismiss: () -> Unit) {
    val duration = model.playback.state.timeline?.duration ?: return
    var query by remember { mutableStateOf(BookChapters.mainTitle(item.title) + " " + item.author) }
    var results by remember { mutableStateOf<List<BookChapters.Edition>>(emptyList()) }
    var searching by remember { mutableStateOf(false) }
    var message by remember { mutableStateOf("") }
    val online = ChapterLookup.enabled(model)
    LaunchedEffect(query) {
        results = emptyList()
        message = ""
        searching = false
        val term = query.trim()
        if (!online || term.isEmpty()) return@LaunchedEffect
        searching = true
        delay(350)
        var failed = false
        val found = BookChapters.Store.entries.flatMap { store ->
            try { ChapterLookup.search(term, store) }
            catch (e: CancellationException) { throw e } catch (e: Exception) { failed = true; emptyList() }
        }
        searching = false
        results = found.distinctBy { it.id }.sortedBy { kotlin.math.abs(it.duration - duration) }
        message = if (failed) "Couldn’t search all stores. Try again." else if (results.isEmpty()) "No editions found." else ""
    }
    BookSheet(onDismiss) {
        Column(Modifier.padding(horizontal = 20.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Heading("Choose edition")
            SearchField(query, { query = it }, "Title or author")
        }
        LazyColumn {
            item { FormRow("Use file chapters", chevron = false, onClick = { model.playback.useFileChapters(); onDismiss() }) }
            if (!online) item { Secondary("Go online and enable “Look up chapter names online” in Settings to search.", Modifier.padding(20.dp)) }
            if (searching) item { LoadingView() }
            if (message.isNotEmpty()) item { Secondary(message, Modifier.padding(20.dp)) }
            items(results, key = { it.id }) { edition ->
                val delta = edition.duration - duration
                FormRow(edition.title, subtitle = listOfNotNull(
                    edition.subtitle.ifEmpty { null },
                    edition.authors.joinToString().ifEmpty { "Unknown author" },
                    if (edition.narrator.isEmpty()) "Unknown narrator" else "Narrated by ${edition.narrator}",
                    "${edition.language.replaceFirstChar { it.uppercase() }} · Audible.${edition.store.rawValue} · ${clock(edition.duration)}" +
                        " (${if (delta > 0) "+" else if (delta < 0) "−" else ""}${clock(kotlin.math.abs(delta))})",
                    "Chapters may be shifted.".takeIf { kotlin.math.abs(delta) > BookChapters.tolerance(duration) },
                ).joinToString("\n"), chevron = false, onClick = {
                    model.scope.launch {
                        try { model.playback.chooseEdition(edition); onDismiss() }
                        catch (e: CancellationException) { throw e }
                        catch (e: Exception) { message = "Couldn’t load chapters for this edition. Try another edition." }
                    }
                })
            }
        }
    }
}

/** The Replay arrow mirrored, so both skip buttons match. */
private val ForwardArrow by lazy {
    androidx.compose.ui.graphics.vector.ImageVector.Builder("Forward", 24.dp, 24.dp, 24f, 24f)
        .addGroup(scaleX = -1f, pivotX = 12f)
        .addPath(androidx.compose.ui.graphics.vector.addPathNodes(
            "M12,5V1L7,6l5,5V7c3.31,0 6,2.69 6,6s-2.69,6 -6,6 -6,-2.69 -6,-6H4c0,4.42 3.58,8 8,8s8,-3.58 8,-8 -3.58,-8 -8,-8z"),
            fill = androidx.compose.ui.graphics.SolidColor(Color.Black))
        .clearGroup().build()
}
