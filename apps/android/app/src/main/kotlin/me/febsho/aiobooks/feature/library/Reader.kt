package me.febsho.aiobooks.feature.library

import android.graphics.BitmapFactory
import java.io.File
import android.content.Intent
import androidx.core.content.FileProvider
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.input.key.*
import androidx.compose.foundation.focusable
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.graphics.drawscope.drawIntoCanvas
import androidx.compose.ui.graphics.drawscope.clipPath
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.graphics.asAndroidPath
import androidx.compose.ui.graphics.Path
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.Image
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.unit.IntSize
import me.febsho.aiobooks.feature.club.*
import me.febsho.aiobooks.feature.reader.*
import androidx.compose.foundation.gestures.*
import androidx.compose.foundation.horizontalScroll
import kotlinx.serialization.Serializable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material.icons.automirrored.filled.List
import androidx.compose.material.icons.automirrored.filled.MenuBook
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.ColorFilter
import androidx.compose.ui.graphics.ColorMatrix
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.ContentDrawScope
import androidx.compose.ui.graphics.drawscope.clipRect
import androidx.compose.ui.graphics.drawscope.withTransform
import androidx.compose.ui.zIndex
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.*
import me.febsho.aiobooks.core.*
import me.febsho.aiobooks.design.*
import me.febsho.aiobooks.kit.*
import me.febsho.aiobooks.shell.*

/** The turning leaf: the flat part, then its back reflected about a slanted crease with a soft shadow. */
private fun ContentDrawScope.pageFold(t: Float, rtl: Boolean, backing: Color, grab: Float) {
    val lift = kotlin.math.sin(t * Math.PI).toFloat()
    withTransform({ if (rtl) scale(-1f, 1f) }) {
        val w = size.width
        val h = size.height
        val x = w * (1 - t)
        val slope = (if (rtl) -1 else 1) * (.5f - grab) * .22f * lift
        // The crease is the line x + slope * (y - h/2); it leans with the point the page was taken at.
        fun edge(y: Float) = x + slope * (y - h / 2)
        fun side(from: (Float) -> Float, to: (Float) -> Float) = Path().apply {
            moveTo(from(0f), 0f); lineTo(to(0f), 0f); lineTo(to(h), h); lineTo(from(h), h); close()
        }
        fun mirrored(y: Float) = 2 * edge(y) - w
        clipPath(side({ -w }, ::edge)) {
            drawRect(backing)
            withTransform({ if (rtl) scale(-1f, 1f) }) { this@pageFold.drawContent() }
        }
        val flap = side(::mirrored, ::edge)
        drawIntoCanvas {
            val paint = android.graphics.Paint().apply {
                color = android.graphics.Color.BLACK
                setShadowLayer(12.dp.toPx(), 0f, 0f, android.graphics.Color.argb(71, 0, 0, 0))
            }
            it.nativeCanvas.drawPath(flap.asAndroidPath(), paint)
        }
        clipPath(flap) {
            drawRect(backing)
            // Reflection across the crease, as two mirrors: upright about x, then by twice the slant.
            val angle = -2 * Math.toDegrees(kotlin.math.atan(slope.toDouble())).toFloat()
            withTransform({
                rotate(angle, Offset(x, h / 2))
                scale(-1f, 1f, Offset(x, h / 2))
                if (rtl) scale(-1f, 1f)
            }) { this@pageFold.drawContent() }
            drawRect(Color(0xfff4f0e8).copy(alpha = .76f))
            drawRect(Brush.horizontalGradient(listOf(Color.Black.copy(alpha = .22f), Color.Transparent,
                Color.White.copy(alpha = .23f), Color.Black.copy(alpha = .17f)), 2 * x - w, x), alpha = lift)
        }
    }
}

private fun tint(r: Float, g: Float, b: Float) = ColorFilter.colorMatrix(ColorMatrix().apply { setToScale(r, g, b, 1f) })
private val paperTones = mapOf("Warm" to tint(1f, .93f, .8f), "Night" to tint(.62f, .55f, .48f))

/** One record per format, with the same fields as the iOS app. */
@Serializable
data class ReaderPaper(
    val layout: String = "Single", val size: String = "Fit page", val tone: String = "Original", val font: Int = 17,
    val turn: String? = null, val rtl: Boolean = false, val edges: Boolean = true, val preload: Boolean = true,
) {
    companion object {
        fun key(account: String, kind: BookKind) = "aio.media.$account.${kind.rawValue}"
        fun load(model: AppModel, kind: BookKind): ReaderPaper =
            model.app.storage.getString(key(model.accountID, kind), null)
                ?.let { runCatching { kitJson.decodeFromString(serializer(), it) }.getOrNull() }
                ?: ReaderPaper(rtl = kind == BookKind.manga, font = when (model.theme.prefs.textSize) {
                    "small" -> 14
                    "large" -> 20
                    else -> 17
                })
    }
    fun save(model: AppModel, kind: BookKind) =
        model.app.storage.edit().putString(key(model.accountID, kind), kitJson.encodeToString(serializer(), this)).apply()
}

/** First page of every spread. */
private fun spreads(count: Int, layout: String): List<Int> = when (layout) {
    "Double" -> (0 until count step 2).toList()
    "Cover + pairs" -> if (count == 0) emptyList() else listOf(0) + (1 until count step 2).toList()
    else -> (0 until count).toList()
}

private class Loaded(val count: Int, val text: String, val image: ImageBitmap?)

private suspend fun AppModel.page(item: LibraryItem, file: Int, page: Int): Loaded {
    val saved = local(item.id)
    val value = saved?.page(file, page) ?: client.readerPage(item.id, file, page)
    var bytes = value.inlineImage
    if (bytes == null && value.image.isNotEmpty()) bytes = client.resource(endpoint.path(value.image)).data
    val bitmap = withContext(Dispatchers.Default) {
        bytes?.let { BitmapFactory.decodeByteArray(it, 0, it.size)?.asImageBitmap() }
    }
    return Loaded(value.count, value.text, bitmap)
}

@Composable
fun ReaderView(model: AppModel, item: LibraryItem) {
    val mark = remember(item.id) { model.positions[item.id] }
    var file by remember(item.id) { mutableIntStateOf(mark?.let { ReaderProgress.resumeFile(it, item.files.size) } ?: 0) }
    var count by remember(item.id, file) { mutableIntStateOf(0) }
    var current by remember(item.id, file) { mutableIntStateOf(0) }
    var failure by remember(item.id, file) { mutableStateOf<String?>(null) }
    var attempt by remember { mutableIntStateOf(0) }
    var chrome by remember { mutableStateOf(true) }
    var paper by remember { mutableStateOf(ReaderPaper.load(model, item.kind)) }
    fun change(next: ReaderPaper) { paper = next; next.save(model, item.kind) }
    val turn = paper.turn ?: model.theme.prefs.turn
    val calm = LocalReducedMotion.current
    var options by remember { mutableStateOf(false) }
    var guided by remember { mutableStateOf(false) }
    var translation by remember { mutableStateOf<String?>(null) }
    var club by remember { mutableStateOf(false) }
    var exporting by remember { mutableStateOf<ImageBitmap?>(null) }
    var recap by remember { mutableStateOf(false) }
    var chapters by remember { mutableStateOf(false) }
    // Where a finger last took hold of the page, as a fraction of its height.
    var grab by remember { mutableFloatStateOf(.5f) }
    var zoomStep by remember { mutableFloatStateOf(1f) }
    var zoomable by remember { mutableStateOf(false) }
    var jumpTo by remember { mutableStateOf<Int?>(null) }
    var jumpMark by remember { mutableStateOf<Bookmark?>(null) }
    var bookmarks by remember { mutableStateOf(false) }
    val index = remember(item.id, file) { ReaderIndex(model, item, file) }
    LaunchedEffect(index, count) { if (count > 0) index.archive(count) }
    var shown by remember { mutableStateOf<ImageBitmap?>(null) }
    val visual = item.kind == BookKind.comic || item.kind == BookKind.manga

    val view = LocalView.current
    val awake = model.theme.prefs.awake
    DisposableEffect(view, awake) {
        val previous = view.keepScreenOn
        view.keepScreenOn = awake
        onDispose { view.keepScreenOn = previous }
    }
    LaunchedEffect(item.id) {
        model.playback.reading = item
        model.record { it.record(item) }
    }
    LaunchedEffect(item.id, file, attempt) {
        failure = null
        try {
            val first = model.page(item, file, 0)
            current = mark?.takeIf { it.file == file || it.value == null }
                ?.let { ReaderProgress.resumePage(it, file, item.files.size, first.count) } ?: 0
            jumpTo?.let { current = it.coerceIn(0, maxOf(0, first.count - 1)); jumpTo = null }
            jumpMark?.let { current = it.page(first.count); jumpMark = null }
            count = first.count
        } catch (e: CancellationException) { throw e } catch (e: Exception) {
            if (!model.expired(e)) failure = errorMessage(e)
        }
    }

    LivingCanvas(paused = true) {
        when {
            failure != null -> Column(Modifier.align(Alignment.Center), horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(12.dp)) {
                ErrorView(failure!!) { attempt++ }
                FileFallback(model, item, file)
            }
            count == 0 -> LoadingView(modifier = Modifier.align(Alignment.Center))
            else -> {
                val layout = if (guided) "Single" else paper.layout
                key(file, count, layout, paper.rtl) {
                    val starts = remember { spreads(count, layout) }
                    val pager = rememberPagerState(starts.indexOfLast { it <= current }.coerceAtLeast(0)) { starts.size }
                    val scope = rememberCoroutineScope()
                    fun last(spread: Int) = (starts.getOrElse(spread + 1) { count }) - 1
                    LaunchedEffect(jumpTo) {
                        jumpTo?.let { page -> pager.scrollToPage(starts.indexOfLast { it <= page }.coerceAtLeast(0)); jumpTo = null }
                    }
                    LaunchedEffect(pager.settledPage) {
                        val spread = pager.settledPage
                        current = starts[spread]
                        model.playback.readPage = current
                        delay(400)
                        val position = ReaderProgress.position(file, item.files.size, last(spread), count)
                        try {
                            model.progress.save(item.id, item.kind, position)
                            model.refreshPositions()
                            model.tracking.sync(item, position, model)
                            if (!model.offline) model.progress.flush()
                        } catch (e: CancellationException) { throw e } catch (e: Exception) { model.expired(e) }
                    }
                    suspend fun move(to: Int) = if (turn == "none" || calm) pager.scrollToPage(to) else pager.animateScrollToPage(to)
                    // Hardware keyboards: arrows turn, + - 0 zoom, Escape closes.
                    val keys = remember { FocusRequester() }
                    LaunchedEffect(Unit) { runCatching { keys.requestFocus() } }
                    HorizontalPager(pager, Modifier.fillMaxSize().pointerInput(Unit) {
                        awaitEachGesture {
                            val down = awaitFirstDown(false, PointerEventPass.Initial)
                            grab = (down.position.y / maxOf(1, size.height)).coerceIn(0f, 1f)
                        }
                    }.onKeyEvent { event ->
                        if (event.type != KeyEventType.KeyDown) return@onKeyEvent false
                        val sign = if (paper.rtl) -1 else 1
                        fun turnBy(by: Int) {
                            grab = .5f
                            scope.launch { move((pager.currentPage + by).coerceIn(0, starts.lastIndex)) }
                        }
                        when (event.key) {
                            Key.DirectionRight -> turnBy(sign)
                            Key.DirectionLeft -> turnBy(-sign)
                            Key.Plus, Key.Equals, Key.NumPadAdd -> zoomStep = (zoomStep * 1.4f).coerceAtMost(6f)
                            Key.Minus, Key.NumPadSubtract -> zoomStep = (zoomStep / 1.4f).coerceAtLeast(1f)
                            Key.Zero -> zoomStep = 1f
                            Key.Escape -> if (guided) guided = false else model.router.media = null
                            else -> return@onKeyEvent false
                        }
                        true
                    }.focusRequester(keys).focusable(), reverseLayout = paper.rtl,
                        beyondViewportPageCount = if (paper.preload) 1 else 0) { index ->
                        val pages = (starts[index]..last(index)).toList()
                        var loaded by remember { mutableStateOf<List<Loaded>?>(null) }
                        var error by remember { mutableStateOf<String?>(null) }
                        LaunchedEffect(index, attempt) {
                            try { loaded = pages.map { model.page(item, file, it) } }
                            catch (e: CancellationException) { throw e }
                            catch (e: Exception) { if (!model.expired(e)) error = errorMessage(e) }
                        }
                        var panels by remember { mutableStateOf<List<ComicPanel>>(emptyList()) }
                        var panel by remember { mutableIntStateOf(0) }
                        var translated by remember { mutableStateOf<List<ImageBitmap?>>(emptyList()) }
                        val images = loaded?.map { it.image }
                        LaunchedEffect(loaded, guided) {
                            panel = 0
                            val image = images?.firstOrNull()
                            panels = if (guided && image != null) detectPanels(image.asAndroidBitmap(), paper.rtl) else emptyList()
                        }
                        LaunchedEffect(loaded, translation) {
                            translated = emptyList()
                            val target = translation
                            if (images != null && target != null) try {
                                translated = images.map { it?.let { image -> translatePage(image.asAndroidBitmap(), target).asImageBitmap() } }
                            } catch (e: CancellationException) { throw e }
                            catch (e: Exception) { model.toast = e.message ?: "Translation failed." }
                        }
                        if (pager.settledPage == index) SideEffect { shown = images?.firstOrNull() }
                        val tap: (Float, Float) -> Unit = { x, width ->
                            val left = x < width * .28f
                            val right = x > width * .72f
                            val forward = (paper.edges || guided) && if (paper.rtl) left else right
                            val back = (paper.edges || guided) && if (paper.rtl) right else left
                            scope.launch {
                                when {
                                    guided && forward && panel < panels.lastIndex -> panel++
                                    guided && back && panel > 0 -> panel--
                                    forward && index < starts.lastIndex -> move(index + 1)
                                    forward && file < item.files.lastIndex -> file++
                                    back && index > 0 -> move(index - 1)
                                    !forward && !back -> chrome = !chrome
                                }
                            }
                        }
                        val backing = LocalCanvasColor.current
                        val curl = !calm && turn == "flip"
                        fun away() = (pager.currentPage - index) + pager.currentPageOffsetFraction
                        Box(Modifier.zIndex(-index.toFloat()).fillMaxSize().graphicsLayer {
                            val away = away()
                            val side = if (paper.rtl) -1 else 1
                            // Curl and fade keep both pages in place; only the leaf itself moves.
                            if (curl || turn == "fade") translationX = side * away * this.size.width
                            if (turn == "fade") alpha = 1f - kotlin.math.abs(away).coerceIn(0f, 1f)
                        }.drawWithContent {
                            val t = away()
                            if (!curl || t <= -1f || t >= 1f) { if (!curl || t == 0f) drawContent(); return@drawWithContent }
                            if (t <= 0f) { drawRect(backing); drawContent(); return@drawWithContent }
                            // Only the artwork turns, never the margins around the fitted page.
                            val image = loaded?.firstOrNull()?.image
                            val height = if (image == null || (paper.size != "Fit page" && !guided)) size.height
                                else minOf(size.height, size.width / (loaded?.size ?: 1) * image.height / image.width)
                            clipRect(top = (size.height - height) / 2, bottom = (size.height + height) / 2) {
                                this@drawWithContent.pageFold(t, paper.rtl, backing, grab)
                            }
                                                }.pointerInput(index, panels.size, paper.edges) {
                            detectTapGestures { tap(it.x, this.size.width.toFloat()) }
                        }, contentAlignment = Alignment.Center) {
                            val spread = loaded
                            when {
                                error != null -> Secondary(error!!)
                                spread == null -> LoadingView()
                                spread.all { it.image != null } -> {
                                    var zoom by remember { mutableFloatStateOf(1f) }
                                    val settled = pager.settledPage == index
                                    LaunchedEffect(settled) { if (settled) { zoomStep = 1f; zoomable = true } }
                                    LaunchedEffect(zoomStep) { if (settled) zoom = zoomStep }
                                    var dx by remember { mutableFloatStateOf(0f) }
                                    var dy by remember { mutableFloatStateOf(0f) }
                                    val transform = rememberTransformableState { factor, pan, _ ->
                                        zoom = (zoom * factor).coerceIn(1f, 6f)
                                        zoomStep = zoom
                                        dx = if (zoom == 1f) 0f else dx + pan.x
                                        dy = if (zoom == 1f) 0f else dy + pan.y
                                    }
                                    val pictures = spread.mapIndexed { i, page -> translated.getOrNull(i) ?: page.image!! }
                                        .let { if (paper.rtl) it.reversed() else it }
                                    val focus = panels.getOrNull(panel)
                                    var box by remember { mutableStateOf(IntSize.Zero) }
                                    // Guided view: scale and centre the current panel of the fitted page.
                                    val first = pictures.first()
                                    val fit = minOf(box.width.toFloat() / first.width, box.height.toFloat() / first.height)
                                    val w = first.width * fit
                                    val h = first.height * fit
                                    val scale by animateFloatAsState(if (focus == null || w <= 0) 1f else maxOf(1f, .96f * minOf(
                                        box.width / (w * focus.width.toFloat()), box.height / (h * focus.height.toFloat()))), Motion.smooth(.32f), label = "zoom")
                                    val moveX by animateFloatAsState(if (focus == null) 0f else w * (.5f - (focus.x + focus.width / 2).toFloat()), Motion.smooth(.32f), label = "x")
                                    val moveY by animateFloatAsState(if (focus == null) 0f else h * (.5f - (focus.y + focus.height / 2).toFloat()), Motion.smooth(.32f), label = "y")
                                    val whole = guided || paper.size == "Fit page"
                                    val gestures = Modifier.fillMaxSize().onSizeChanged { box = it }
                                        .transformable(transform, canPan = { zoom > 1f })
                                        .graphicsLayer(scaleX = zoom * scale, scaleY = zoom * scale,
                                            translationX = (if (zoom == 1f) 0f else dx) + moveX * scale,
                                            translationY = (if (zoom == 1f) 0f else dy) + moveY * scale)
                                    if (whole) Row(gestures, horizontalArrangement = Arrangement.Center, verticalAlignment = Alignment.CenterVertically) {
                                        pictures.forEach {
                                            Image(it, "Page", Modifier.weight(1f).fillMaxHeight(), contentScale = ContentScale.Fit,
                                                alignment = if (pictures.size == 1) Alignment.Center else if (it === pictures.first()) Alignment.CenterEnd else Alignment.CenterStart,
                                                colorFilter = paperTones[paper.tone])
                                        }
                                    } else BoxWithConstraints(gestures, contentAlignment = Alignment.Center) {
                                        val width = maxWidth * if (paper.size == "Enlarge") 1.65f else 1f
                                        Box(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).horizontalScroll(rememberScrollState())) {
                                            Row(Modifier.width(width).heightIn(min = this@BoxWithConstraints.maxHeight), verticalAlignment = Alignment.CenterVertically) {
                                                pictures.forEach {
                                                    Image(it, "Page", Modifier.weight(1f).aspectRatio(it.width.toFloat() / it.height),
                                                        contentScale = ContentScale.Fit, colorFilter = paperTones[paper.tone])
                                                }
                                            }
                                        }
                                    }
                                }
                                else -> SelectionContainer {
                                    Row(Modifier.fillMaxSize().statusBarsPadding(), horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                                        spread.forEach { page ->
                                            Text(page.text, Modifier.weight(1f).fillMaxHeight().verticalScroll(rememberScrollState())
                                                .padding(horizontal = if (spread.size > 1) 12.dp else 24.dp, vertical = 72.dp),
                                                fontFamily = FontFamily.Serif, fontSize = (paper.font + 1).sp, lineHeight = ((paper.font + 1) * 1.55f).sp)
                                        }
                                    }
                                }
                            }
                        }
                    }
                    if (chrome && zoomable && LocalConfiguration.current.screenWidthDp > 600) {
                        Row(Modifier.align(Alignment.TopEnd).statusBarsPadding().padding(top = 70.dp, end = 12.dp),
                            horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            GlassIconButton(Icons.Default.ZoomOut, "Zoom out", { zoomStep = (zoomStep / 1.4f).coerceAtLeast(1f) })
                            GlassIconButton(Icons.Default.ZoomIn, "Zoom in", { zoomStep = (zoomStep * 1.4f).coerceAtMost(6f) })
                        }
                    }
                    if (chrome) {
                        Row(Modifier.align(Alignment.TopCenter).fillMaxWidth().statusBarsPadding().padding(12.dp),
                            horizontalArrangement = Arrangement.SpaceBetween) {
                            GlassIconButton(Icons.Default.Close, "Close", { model.router.media = null })
                            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                if (index.hasContents(count))
                                    GlassIconButton(Icons.AutoMirrored.Filled.List, "Chapters", { chapters = true })
                                val here = starts[pager.currentPage]..last(pager.currentPage)
                                val marked = model.account.bookmarks.bookmarks(item.id).any { it.file == file && it.page(count) in here }
                                GlassIconButton(if (marked) Icons.Default.Bookmark else Icons.Default.BookmarkBorder,
                                    if (marked) "Bookmarks, this page has one" else "Bookmarks", { bookmarks = true })
                                GlassMenuButton(Icons.Default.MoreHoriz, "More", listOf(
                                    BookAction("Previously on", Icons.AutoMirrored.Filled.MenuBook) { recap = true },
                                    BookAction("Book club", Icons.Default.Groups) { club = true },
                                ))
                                GlassIconButton(Icons.Default.Tune, "Reading options", { options = true })
                            }
                        }
                        Column(Modifier.align(Alignment.BottomCenter).navigationBarsPadding().padding(20.dp),
                            horizontalAlignment = Alignment.CenterHorizontally) {
                            var drag by remember { mutableStateOf<Float?>(null) }
                            val at = drag?.let { starts[it.toInt()] } ?: starts[pager.currentPage]
                            val title = index.starts.keys.filter { it <= at }.maxOrNull()?.let { index.starts[it] }
                                ?: if (index.showFiles) index.fileTitle(file) else null
                            if (title != null) Secondary(title)
                            Secondary("Page ${at + 1} of $count")
                            if (starts.size > 1) IOSSlider(drag ?: pager.currentPage.toFloat(), { drag = it },
                                range = 0f..starts.lastIndex.toFloat(), onFinished = {
                                    drag?.let { scope.launch { pager.scrollToPage(it.toInt()) } }
                                    drag = null
                                })
                        }
                    }
                }
            }
        }
        if (count == 0) GlassIconButton(Icons.Default.Close, "Close", { model.router.media = null },
            Modifier.align(Alignment.TopStart).statusBarsPadding().padding(12.dp))
    }
    if (club) ClubSheet(model, item.club, model.positions[item.id]?.let { it.done to "Page ${current + 1}" }) { club = false }
    exporting?.let { PanelExport(it, paper.rtl) { exporting = null } }
    if (recap) ReaderRecap(model, item, file, current, count, paper.rtl) { recap = false }
    if (chapters) ContentsSheet(index, current, count, { chosen, page ->
        jumpTo = page
        if (chosen != file) file = chosen
    }) { chapters = false }
    if (bookmarks) {
        val chapter = index.starts.keys.filter { it <= current }.maxOrNull()?.let { index.starts[it] }
        val draft = remember(current, file) { Bookmark(item = item.id, file = file, page = current, count = count,
            label = listOfNotNull(chapter, "Page ${current + 1}").joinToString(" · ")) }
        BookmarkSheet(model, item, draft, { mark ->
            if (mark.file == file) jumpTo = mark.page(count)
            else if (mark.file in item.files.indices) { jumpMark = mark; file = mark.file }
        }) { bookmarks = false }
    }
    if (options) BookSheet({ options = false }) {
        Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            @Composable fun pick(title: String, values: List<Pair<String, String>>, selected: String, set: (String) -> Unit) {
                Column(Modifier.padding(horizontal = 20.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Secondary(title)
                    Chips(values.map { it.second }, values.indexOfFirst { it.first == selected }, { set(values[it].first) })
                }
            }
            fun same(vararg names: String) = names.map { it to it }
            FormSection {
                model.downloadActions(item).forEach { action ->
                    FormRow(action.title, onClick = { action.perform(); options = false }, chevron = false)
                }
            }
            SwitchFormatButton(model, item)
            if (model.local(item.id) != null && !visual)
                Box(Modifier.padding(horizontal = 20.dp)) { Secondary("Downloaded pages keep their original text size. Remove the download to reflow the text.") }
            if (visual) FormRow("Panel by panel", chevron = false) { IOSSwitch(guided, { guided = it }) }
            if (guided) Box(Modifier.padding(horizontal = 20.dp)) { Secondary("Tap either side or swipe to move. Pages without clear gutters appear in full.") }
            if (!guided) pick("Layout", same("Single", "Double", "Cover + pairs"), paper.layout) { change(paper.copy(layout = it)) }
            if (!visual) pick("Text size", listOf("14" to "S", "17" to "M", "20" to "L", "24" to "XL"), paper.font.toString()) { change(paper.copy(font = it.toInt())) }
            if (!guided && visual) pick("Page size", same("Fit page", "Fit width", "Enlarge"), paper.size) { change(paper.copy(size = it)) }
            pick("Paper", same("Original", "Warm", "Night"), paper.tone) { change(paper.copy(tone = it)) }
            if (visual) pick("Translate text on the page", listOf("" to "Off") + translationLanguages.map { it to languageName(it) },
                translation.orEmpty()) { translation = it.ifEmpty { null } }
            if (translation != null) Box(Modifier.padding(horizontal = 20.dp)) { Secondary("Translated on this device. The first use may ask to download the language.") }
            pick("Page turn", listOf("flip" to "Curl", "fade" to "Fade", "none" to "Instant"), turn) { change(paper.copy(turn = it)) }
            pick("Direction", listOf("no" to "Left to right", "yes" to "Right to left"), if (paper.rtl) "yes" else "no") { change(paper.copy(rtl = it == "yes")) }
            FormRow("Tap edges to turn", chevron = false) { IOSSwitch(paper.edges, { change(paper.copy(edges = it)) }) }
            FormRow("Preload pages", chevron = false) { IOSSwitch(paper.preload, { change(paper.copy(preload = it)) }) }
            if (visual) shown?.let { image ->
                FormRow("Save or share panel", onClick = { exporting = image; options = false })
            }
            if (item.files.size > 1) FormSection(header = "File") {
                item.files.forEachIndexed { i, entry ->
                    FormRow(entry.name, chevron = false, onClick = { file = i; options = false }) {
                        if (i == file) androidx.compose.material3.Icon(Icons.Default.Check, "Selected")
                    }
                }
            }
        }
    }
}

/** When pages cannot be shown, the book file itself can still be handed to another app. */
@Composable
private fun FileFallback(model: AppModel, item: LibraryItem, file: Int) {
    val entry = item.files.getOrNull(file) ?: return
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var busy by remember { mutableStateOf(false) }
    val original = model.local(item.id)?.original(file)
    fun share(source: File) {
        val uri = FileProvider.getUriForFile(context, context.packageName + ".files", source)
        context.startActivity(Intent.createChooser(Intent(Intent.ACTION_SEND).setType("application/octet-stream")
            .putExtra(Intent.EXTRA_STREAM, uri).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION), null))
    }
    if (busy) LoadingView() else GlassButton({
        busy = true
        scope.launch {
            try {
                val name = entry.name.substringAfterLast('/').ifEmpty { "book" }
                val ext = entry.ext.trim('.')
                val target = File(File(context.cacheDir, "share").apply { mkdirs() },
                    if (ext.isEmpty() || name.endsWith(".$ext", true)) name else "$name.$ext")
                if (original != null) withContext(Dispatchers.IO) { original.copyTo(target, true) }
                else {
                    target.delete()
                    val response = model.client.downloadResource(entry.url, target)
                    check(response.code == 200)
                }
                share(target)
            } catch (e: CancellationException) { throw e } catch (e: Exception) { model.report(e) }
            finally { busy = false }
        }
    }) { Text(if (original != null) "Open downloaded file in another app" else "Download file") }
}
