package me.febsho.aiobooks.feature.library

import androidx.compose.ui.draw.clip
import androidx.compose.foundation.shape.RoundedCornerShape
import android.graphics.BitmapFactory
import java.io.File
import android.content.Intent
import androidx.core.content.FileProvider
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.currentStateAsState
import androidx.compose.ui.graphics.toArgb
import kotlinx.serialization.json.*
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
import androidx.compose.foundation.background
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
private fun paperFilter(tone: String, visual: Boolean) = when (tone) {
    "Warm" -> tint(1f, .93f, .8f)
    "Night" -> if (visual) tint(.62f, .55f, .48f) else ColorFilter.colorMatrix(ColorMatrix(floatArrayOf(
        -.77f, 0f, 0f, 0f, 221f, 0f, -.77f, 0f, 0f, 221f, 0f, 0f, -.77f, 0f, 221f, 0f, 0f, 0f, 1f, 0f
    )))
    else -> null
}

private fun styled(bitmap: ImageBitmap, tone: String, visual: Boolean): ImageBitmap {
    if (tone == "Original") return bitmap
    val values = when (tone) {
        "Warm" -> floatArrayOf(1f, .93f, .8f)
        "Night" -> if (visual) floatArrayOf(.62f, .55f, .48f) else floatArrayOf(-.77f, -.77f, -.77f)
        else -> return bitmap
    }
    val bias = if (tone == "Night" && !visual) 221f else 0f
    val image = bitmap.asAndroidBitmap()
    val result = android.graphics.Bitmap.createBitmap(image.width, image.height, android.graphics.Bitmap.Config.ARGB_8888)
    val paint = android.graphics.Paint(android.graphics.Paint.FILTER_BITMAP_FLAG).apply {
        colorFilter = android.graphics.ColorMatrixColorFilter(floatArrayOf(
            values[0], 0f, 0f, 0f, bias, 0f, values[1], 0f, 0f, bias, 0f, 0f, values[2], 0f, bias, 0f, 0f, 0f, 1f, 0f
        ))
    }
    android.graphics.Canvas(result).drawBitmap(image, 0f, 0f, paint)
    return result.asImageBitmap()
}

/** One record per format, with the same fields as the iOS app. */
@Serializable
data class ReaderPaper(
    val layout: String = "Single", val size: String = "Fit page", val tone: String = "Original", val font: Int = 17,
    val turn: String? = null, val rtl: Boolean = false, val edges: Boolean = true, val preload: Boolean = true,
    val translateTo: String = "", val automaticLayout: Boolean = false,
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
                }, automaticLayout = true)
    }
    fun shared(defaultTurn: String) = buildJsonObject {
        put("layout", layout)
        if (automaticLayout) put("automaticLayout", true)
        put("size", size)
        put("tone", tone)
        put("turn", turn ?: defaultTurn)
        put("rtl", rtl)
        put("edges", edges)
        put("preload", preload)
        put("translateTo", translateTo)
    }

    fun save(model: AppModel, item: LibraryItem, previous: ReaderPaper) {
        if (copy(font = previous.font) != previous)
            model.preferences.change("reader.${item.kind.rawValue}", shared(model.theme.prefs.turn))
        if (font != previous.font) {
            val key = "title.${item.id}"
            model.preferences.put(key, (model.preferences.value<TitleSettings>(key) ?: TitleSettings()).copy(font = font))
        }
    }
}

internal class Loaded(val count: Int, val text: String, val image: ImageBitmap?)

private suspend fun AppModel.page(item: LibraryItem, file: Int, page: Int, options: ReaderOptions): Loaded =
    withContext(Dispatchers.IO) {
        val value = local(item.id)?.page(file, page) ?: client.readerPage(item.id, file, page, options)
        decodePage(value, item.id, file, page, options)
    }

internal suspend fun AppModel.decodePage(value: ReaderPage, item: String, file: Int, page: Int, options: ReaderOptions): Loaded {
    val bitmap = withContext(Dispatchers.IO) {
        val bytes = value.inlineImage ?: if (value.image.isNotEmpty())
            client.readerImage(item, file, page, options).data else null
        bytes?.let {
            val dimensions = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeByteArray(it, 0, it.size, dimensions)
            var sample = 1
            val limit = maxOf(480, options.width ?: 1800)
            while (dimensions.outWidth / sample > limit * 1.5 || dimensions.outHeight / sample > 4200) sample *= 2
            val decode = BitmapFactory.Options().apply { inSampleSize = sample }
            BitmapFactory.decodeByteArray(it, 0, it.size, decode)?.asImageBitmap()
        }
    }
    return Loaded(value.count, value.text, bitmap)
}

@Composable
fun ReaderView(model: AppModel, item: LibraryItem) {
    val safe = if (LocalBookWindow.current.wide)
        Modifier.windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Horizontal)) else Modifier
    BoxWithConstraints(Modifier.fillMaxSize().then(safe)) {
        ReaderContent(model, item, BookWindow(maxWidth, maxHeight))
    }
}

@Composable
private fun ReaderContent(model: AppModel, item: LibraryItem, window: BookWindow) {
    val mark = remember(item.id) { model.positions[item.id] }
    val initialBookmark = remember(item.id) { model.router.media?.bookmark?.takeIf { it.file in item.files.indices } }
    var file by remember(item.id) { mutableIntStateOf(initialBookmark?.file ?: mark?.let { ReaderProgress.resumeFile(it, item.files.size) } ?: 0) }
    var count by remember(item.id, file) { mutableIntStateOf(0) }
    var current by remember(item.id, file) { mutableIntStateOf(0) }
    var failure by remember(item.id, file) { mutableStateOf<String?>(null) }
    var attempt by remember { mutableIntStateOf(0) }
    var chrome by remember { mutableStateOf(true) }
    val oldPaper = remember(item.id) { ReaderPaper.load(model, item.kind) }
    val paper = (model.preferences.value<ReaderPaper>("reader.${item.kind.rawValue}") ?: oldPaper).copy(
        font = model.preferences.value<TitleSettings>("title.${item.id}")?.font
            ?.takeIf { it in listOf(14, 17, 20, 24) } ?: oldPaper.font)
    fun change(next: ReaderPaper) { next.save(model, item, paper) }
    val turn = paper.turn ?: model.theme.prefs.turn
    val calm = LocalReducedMotion.current
    var options by remember { mutableStateOf(false) }
    var guided by remember { mutableStateOf(false) }
    var showOriginal by remember(paper.translateTo) { mutableStateOf(false) }
    val translation = paper.translateTo.takeIf { it.isNotBlank() && !showOriginal }
    var translationState by remember { mutableStateOf<String?>(null) }
    var translationFailure by remember { mutableStateOf(false) }
    var search by remember { mutableStateOf(false) }
    var club by remember { mutableStateOf(false) }
    var exporting by remember { mutableStateOf(false) }
    var recap by remember { mutableStateOf(false) }
    var chapters by remember { mutableStateOf(false) }
    // Where a finger last took hold of the page, as a fraction of its height.
    var grab by remember { mutableFloatStateOf(.5f) }
    var zoomStep by remember { mutableFloatStateOf(1f) }
    var zoomable by remember { mutableStateOf(false) }
    var jumpTo by remember { mutableStateOf<Int?>(null) }
    var jumpMark by remember { mutableStateOf(initialBookmark) }
    var bookmarks by remember { mutableStateOf(false) }
    val visual = item.kind == BookKind.comic || item.kind == BookKind.manga
    val density = LocalDensity.current.density.toDouble()
    val suggestedLayout = when {
        visual && window.wide && window.landscape && paper.size == "Fit page" -> "Cover + pairs"
        !visual && window.expanded && window.landscape -> "Double"
        else -> "Single"
    }
    val layout = when {
        guided -> "Single"
        paper.automaticLayout && paper.layout == "Single" -> suggestedLayout
        else -> paper.layout
    }
    val ext = item.files.getOrNull(file)?.let { it.ext.ifBlank { it.name.substringAfterLast('.', "") } }.orEmpty()
    val reflow = readerUsesTextLayout(ext)
    val pagesAcross = if (layout == "Single") 1 else 2
    val width = if (window.wide && reflow) minOf(window.width, ReadingWidth * pagesAcross) else window.width
    val networkOptions = readerOptions(width.value.toDouble(), window.height.value.toDouble(),
        density, pagesAcross == 2, reflow, paper.font, paper.size)
    val request = model.local(item.id)?.options ?: networkOptions
    var countLayout by remember(item.id, file) { mutableStateOf<String?>(null) }
    var renderedWindow by remember(item.id, file) { mutableStateOf<BookWindow?>(null) }
    val index = remember(item.id, file, request.layout) { ReaderIndex(model, item, file, request.layout) }
    LaunchedEffect(index, count, countLayout) {
        if (count > 0 && countLayout == request.layout) index.archive(count)
    }
    var shown by remember { mutableStateOf<List<Pair<Int, Loaded>>>(emptyList()) }
    var shownPanel by remember { mutableIntStateOf(-1) }
    var naturalFile by remember { mutableStateOf<Int?>(null) }
    var lastDisplayed by remember(item.id, file, request.layout, layout) { mutableStateOf<Int?>(null) }
    val coverage = remember(item.id) { CoverageStore(model, item, "readerCoverage", ReadingCoverage.serializer(), ReadingCoverage()) }
    var nextTitle by remember(item.id) { mutableStateOf<LibraryItem?>(null) }
    val tone = remember(paper.tone, visual) { paperFilter(paper.tone, visual) }
    val backdrop = rememberGlassBackdrop()
    val activityClock = remember(item.id) { ActivityClock() }
    val life = LocalLifecycleOwner.current.lifecycle.currentStateAsState()
    val ready by rememberUpdatedState(shown.isNotEmpty() && failure == null && countLayout == request.layout)
    val visible by rememberUpdatedState(life.value == Lifecycle.State.RESUMED && model.router.media?.item?.id == item.id)
    var lastReadPages by remember(file, request.layout) { mutableStateOf<List<Int>>(emptyList()) }
    LaunchedEffect(item.id) {
        while (true) {
            delay(ActivityClock.tickInterval.inWholeMilliseconds)
            if (ready && visible) model.record {
                activityClock.tick(reading = item, pageReady = true, readerVisible = true, into = it)
            } else activityClock.audioStarted()
        }
    }

    val view = LocalView.current
    val awake = model.theme.prefs.awake
    // Books fill the whole screen with paper, so the clock has to be readable on a light page.
    val darkSurround = model.theme.prefs.readerSurround == "dark"
    val lightPaper = !visual && !darkSurround && paper.tone != "Night"
    DisposableEffect(view, lightPaper) {
        val window = generateSequence(view.context) { (it as? android.content.ContextWrapper)?.baseContext }
            .filterIsInstance<android.app.Activity>().firstOrNull()?.window
        val bars = window?.let { androidx.core.view.WindowCompat.getInsetsController(it, view) }
        bars?.isAppearanceLightStatusBars = lightPaper
        onDispose { bars?.isAppearanceLightStatusBars = false }
    }
    DisposableEffect(view, awake) {
        val previous = view.keepScreenOn
        view.keepScreenOn = awake
        onDispose { view.keepScreenOn = previous }
    }
    LaunchedEffect(item.id) {
        model.playback.reading = item
        model.record { it.record(item) }
    }
    LaunchedEffect(item.id, file, attempt, request, model.offline) {
        failure = null
        try {
            val resizing = renderedWindow?.let { it != window && (it.wide || window.wide) } == true
            if (resizing && countLayout != request.layout) delay(150)
            val first = withTimeoutOrNull(60_000) { model.page(item, file, 0, request) }
                ?: error("The file took too long to open.")
            require(first.count > 0) { "This file has no readable pages." }
            val previous = count.takeIf { it > 0 }?.let { ReaderProgress.position(file, item.files.size, current, it) } ?: mark
            current = previous?.takeIf { it.file == file || it.value == null }
                ?.let { ReaderProgress.resumePage(it, file, item.files.size, first.count) } ?: 0
            jumpTo?.let { current = it.coerceIn(0, maxOf(0, first.count - 1)); jumpTo = null }
            jumpMark?.let { current = it.page(first.count); jumpMark = null }
            countLayout = request.layout
            count = first.count
        } catch (e: CancellationException) { throw e } catch (e: Exception) {
            model.expired(e); failure = errorMessage(e)
        }
    }

    LivingCanvas(paused = true) {
        when {
            failure != null -> Column(Modifier.align(Alignment.Center), horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(12.dp)) {
                ErrorView(failure!!) { attempt++ }
                FileFallback(model, item, file)
            }
            count == 0 || countLayout != request.layout -> LoadingView(modifier = Modifier.align(Alignment.Center))
            else -> {
                key(file, count, layout, paper.rtl, request.layout) {
                    val starts = remember { readerSpreads(count, layout) }
                    val initialSpread = remember { starts.indexOfLast { it <= current }.coerceAtLeast(0) }
                    val pager = rememberPagerState(initialSpread) { starts.size }
                    // A change in the viewport can expose a second page without a page turn.
                    var awaitingTurn by remember {
                        mutableStateOf(renderedWindow?.let { it != window && (it.wide || window.wide) } == true)
                    }
                    SideEffect { renderedWindow = window }
                    val scope = rememberCoroutineScope()
                    fun last(spread: Int) = (starts.getOrElse(spread + 1) { count }) - 1
                    var jumped by remember { mutableStateOf(false) }
                    LaunchedEffect(jumpTo, jumpMark) {
                        val page = jumpMark?.page(count) ?: jumpTo
                        if (page != null) {
                            val destination = starts.indexOfLast { it <= page }.coerceAtLeast(0)
                            if (destination != pager.settledPage) {
                                jumped = true
                                lastDisplayed = null
                                pager.scrollToPage(destination)
                            }
                            jumpTo = null
                            jumpMark = null
                        }
                    }
                    LaunchedEffect(pager.settledPage) {
                        val spread = pager.settledPage
                        if (awaitingTurn && spread == initialSpread) return@LaunchedEffect
                        awaitingTurn = false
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
                    HorizontalPager(pager, Modifier.fillMaxSize().recordGlass(if (chrome) backdrop else null).pointerInput(Unit) {
                        awaitEachGesture {
                            val down = awaitFirstDown(false, PointerEventPass.Initial)
                            activityClock.readerInteracted()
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
                        LaunchedEffect(index, attempt, request, model.offline) {
                            error = null
                            try {
                                loaded = withTimeoutOrNull(60_000) { pages.map { model.page(item, file, it, request) } }
                                    ?: error("The page took too long to load.")
                            }
                            catch (e: CancellationException) { throw e }
                            catch (e: Exception) { model.expired(e); error = errorMessage(e) }
                        }
                        var panels by remember { mutableStateOf<List<ComicPanel>>(emptyList()) }
                        var panel by remember { mutableIntStateOf(0) }
                        var translated by remember { mutableStateOf<List<Loaded>>(emptyList()) }
                        val images = loaded?.map { it.image }
                        LaunchedEffect(loaded, guided, paper.rtl) {
                            panel = 0
                            val image = images?.firstOrNull()
                            panels = if (guided && image != null) detectPanels(image.asAndroidBitmap(), paper.rtl) else emptyList()
                        }
                        val settled = pager.settledPage == index
                        LaunchedEffect(loaded, translation, settled, model.offline) {
                            translated = emptyList()
                            if (!settled) return@LaunchedEffect
                            translationState = null
                            translationFailure = false
                            val source = loaded ?: return@LaunchedEffect
                            val target = translation ?: return@LaunchedEffect
                            translationState = "Translating…"
                            try {
                                translated = source.mapIndexed { i, leaf ->
                                    model.translateLeaf(item, file, pages[i], leaf, request, target, visual) {
                                        translationState = "Preparing language · ${(it * 100).toInt()}%"
                                    }
                                }
                                translationState = null
                            } catch (e: CancellationException) { throw e }
                            catch (e: Exception) {
                                translationFailure = true
                                translationState = e.message ?: "Translation failed."
                            }
                        }
                        val displayed = if (translation != null && translated.isNotEmpty()) translated else loaded
                        if (settled) SideEffect {
                            shown = displayed?.let { pages.zip(it) }.orEmpty()
                            shownPanel = if (guided) panel else -1
                        }
                        LaunchedEffect(settled, loaded) {
                            if (!settled || loaded == null || (awaitingTurn && index == initialSpread)) return@LaunchedEffect
                            val end = last(index)
                            val viewed = pages.count { it !in lastReadPages }
                            if (viewed > 0) model.record { activityClock.viewedPages(viewed, item, it) }
                            lastReadPages = pages
                            coverage.value = coverage.value.see(file, count, request.layout.orEmpty(), starts[index], end)
                            coverage.persist()
                            val turned = !jumped && (lastDisplayed == index - 1 || naturalFile == file)
                            if (coverage.value.finished(file, item.files.size, end, turned)) model.saved.mark(item, true)
                            if (turned && file == item.files.lastIndex && end == count - 1) {
                                nextTitle = nextInSeries(item, model.works.collapse(model.library.filter { !model.saved.isFinished(it) && (!model.offline || model.local(it.id) != null) }))
                            }
                            naturalFile = null
                            lastDisplayed = index
                            jumped = false
                        }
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
                                    forward && file < item.files.lastIndex -> { naturalFile = file + 1; file++ }
                                    back && index > 0 -> move(index - 1)
                                    !forward && !back -> chrome = !chrome
                                }
                            }
                        }
                        val latestTap by rememberUpdatedState(tap)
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
                            detectTapGestures { latestTap(it.x, this.size.width.toFloat()) }
                        }, contentAlignment = Alignment.Center) {
                            val spread = displayed
                            when {
                                error != null -> ErrorView(error.orEmpty()) { attempt++ }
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
                                    val pictures = spread.mapNotNull { it.image }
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
                                    // A dark surround keeps the sheet between the header and the dock while they show.
                                    val inset = if (darkSurround && chrome) Modifier.statusBarsPadding()
                                        .navigationBarsPadding().padding(top = 64.dp, bottom = 96.dp) else Modifier
                                    val frame = if (!visual) inset.adaptiveWidth(ReadingWidth * pictures.size) else Modifier
                                    val gestures = frame.fillMaxSize().onSizeChanged { box = it }
                                        .transformable(transform, canPan = { zoom > 1f })
                                        .graphicsLayer(scaleX = zoom * scale, scaleY = zoom * scale,
                                            translationX = (if (zoom == 1f) 0f else dx) + moveX * scale,
                                            translationY = (if (zoom == 1f) 0f else dy) + moveY * scale)
                                    if (whole) Row(gestures, horizontalArrangement = Arrangement.Center, verticalAlignment = Alignment.CenterVertically) {
                                        pictures.forEach {
                                            Image(it, "Page", Modifier.weight(1f).fillMaxHeight(), contentScale = ContentScale.Fit,
                                                alignment = if (pictures.size == 1) Alignment.Center else if (it === pictures.first()) Alignment.CenterEnd else Alignment.CenterStart,
                                                colorFilter = tone)
                                        }
                                    } else BoxWithConstraints(gestures, contentAlignment = Alignment.Center) {
                                        val width = maxWidth * if (paper.size == "Enlarge") 1.65f else 1f
                                        Box(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).horizontalScroll(rememberScrollState())) {
                                            Row(Modifier.width(width).heightIn(min = this@BoxWithConstraints.maxHeight), verticalAlignment = Alignment.CenterVertically) {
                                                pictures.forEach {
                                                    Image(it, "Page", Modifier.weight(1f).aspectRatio(it.width.toFloat() / it.height),
                                                        contentScale = ContentScale.Fit, colorFilter = tone)
                                                }
                                            }
                                        }
                                    }
                                }
                                else -> SelectionContainer {
                                    val sheet = when (paper.tone) {
                                        "Night" -> Color(0xff181818)
                                        "Warm" -> Color(0xfffaedd1)
                                        else -> Color.White
                                    }
                                    Box(Modifier.fillMaxSize().background(if (darkSurround) Color.Black else sheet).statusBarsPadding(),
                                        contentAlignment = Alignment.TopCenter) {
                                        Row(Modifier.adaptiveWidth(ReadingWidth * spread.size).fillMaxSize()
                                            .then(if (darkSurround) Modifier.padding(horizontal = 8.dp, vertical = 64.dp)
                                                .clip(RoundedCornerShape(12.dp)).background(sheet) else Modifier),
                                            horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                                            val leaves = if (window.wide && paper.rtl) spread.reversed() else spread
                                            leaves.forEach { page ->
                                                Text(page.text, Modifier.weight(1f).fillMaxHeight().verticalScroll(rememberScrollState())
                                                    .padding(horizontal = if (spread.size > 1) 12.dp else 24.dp, vertical = if (darkSurround) 20.dp else 72.dp),
                                                    fontFamily = FontFamily.Serif, fontSize = paper.font.sp, lineHeight = (paper.font * 1.55f).sp,
                                                    color = if (paper.tone == "Night") Color(0xffdddddd) else Color(0xff171717))
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                    GlassBackdrop(backdrop) {
                    if (chrome && zoomable && window.wide) {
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
                                val language = remember { java.util.Locale.getDefault().language.takeIf { it in translationLanguages } ?: "de" }
                                GlassIconButton(Icons.Default.Translate, if (translation != null) "Show original" else "Translate", {
                                    if (paper.translateTo.isBlank()) change(paper.copy(translateTo = language)) else showOriginal = !showOriginal
                                }, prominent = translation != null)
                                GlassIconButton(if (marked) Icons.Default.Bookmark else Icons.Default.BookmarkBorder,
                                    if (marked) "Bookmarks, this page has one" else "Bookmarks", { bookmarks = true })
                                GlassMenuButton(Icons.Default.MoreHoriz, "More", listOfNotNull(
                                    BookAction("Previously on", Icons.AutoMirrored.Filled.MenuBook) { recap = true },
                                    BookAction("Book club", Icons.Default.Groups) { club = true },
                                    BookAction("Save or share panel", Icons.Default.Share, enabled = shown.isNotEmpty()) { exporting = true },
                                    BookAction("Search in book", Icons.Default.Search) { search = true }.takeIf { !visual },
                                    model.finishAction(item),
                                ))
                                GlassIconButton(Icons.Default.Tune, "Reading options", { options = true })
                            }
                        }
                        val at = starts[pager.currentPage]
                        fun go(page: Int) { naturalFile = null; jumpTo = page }
                        val chapter = index.starts.keys.filter { it <= at }.maxOrNull()
                        val entries = item.files.indices.flatMap { chapterFile ->
                            val rows = if (chapterFile == file) index.starts.entries.sortedBy { it.key }.map { (page, name) ->
                                TimelineEntry(name, page.toFloat() / maxOf(1, count - 1), page == chapter,
                                    "Page ${page + 1}", index.levels[page] ?: 0) { go(page) }
                            } else emptyList()
                            if (index.showFiles) listOf(TimelineEntry(index.fileTitle(chapterFile),
                                current = chapterFile == file && chapter == null) {
                                go(0)
                                if (chapterFile != file) file = chapterFile
                            }) + rows else rows
                        }
                        Column(Modifier.align(Alignment.BottomCenter).navigationBarsPadding().padding(12.dp),
                            horizontalAlignment = Alignment.CenterHorizontally) {
                            nextTitle?.let { next ->
                                GlassButton({
                                    model.router.media = null
                                    model.open(next)
                                }, Modifier.padding(bottom = 6.dp)) {
                                    Text("Next in series · ${next.title}", maxLines = 1)
                                }
                            }
                            if (paper.translateTo.isNotBlank()) {
                                translationState?.let { status ->
                                    GlassSurface(Modifier.padding(bottom = 4.dp), refract = false) {
                                        Secondary(status, Modifier.padding(8.dp), lines = 2)
                                    }
                                }
                                val retry = translationFailure && !showOriginal
                                if (retry) GlassButton({
                                    showOriginal = !showOriginal
                                }, Modifier.padding(bottom = 6.dp)) {
                                    Text("Keep original", maxLines = 1)
                                }
                            }
                            MediaTimeline(model, item, "Page ${at + 1} of $count", at.toFloat() / maxOf(1, count - 1), entries,
                                { it.takeIf { it.file == file }?.page(count)?.toFloat()?.div(maxOf(1, count - 1)) },
                                { Bookmark(item = item.id, file = file, page = current, count = count, label = "Page ${current + 1}") },
                                { mark ->
                                    naturalFile = null
                                    if (mark.file == file) go(mark.page(count))
                                    else if (mark.file in item.files.indices) { jumpMark = mark; file = mark.file }
                                }, { go((it * (count - 1)).toInt()) }) { close ->
                                ReaderThumbnails(count, current, tone, { page ->
                                    try {
                                        val leaf = model.page(item, file, page, request.copy(width = 280))
                                        leaf.image ?: textPageImage(leaf.text, paper.font, request.layout)
                                    } catch (e: CancellationException) { throw e } catch (_: Exception) { null }
                                }) { go(it); close() }
                            }
                        }
                    }
                }
            }
        }
        }
        if (count == 0) GlassIconButton(Icons.Default.Close, "Close", { model.router.media = null },
            Modifier.align(Alignment.TopStart).statusBarsPadding().padding(12.dp))
    }
    if (club) ClubSheet(model, item.club, model.positions[item.id]?.let { it.done to "Page ${current + 1}" }) { club = false }
    if (exporting) {
        val snapshot = remember { shown }
        val snapshotFile = remember { file }
        val snapshotTarget = remember { translation.takeIf { translationState == null } }
        PanelExport(snapshot.map { it.first }, paper.rtl, initialPanel = shownPanel, loadPage = { page ->
            val leaf = snapshot.firstOrNull { it.first == page }?.second ?: error("Page is unavailable.")
            val image = if (leaf.image != null && !model.offline && model.local(item.id) == null) {
                try {
                    val full = request.copy(width = 2800)
                    val original = model.page(item, snapshotFile, page, full)
                    val target = snapshotTarget
                    val rendered = if (target != null) model.translateLeaf(item, snapshotFile, page, original, full, target, visual) {}
                        else original
                    rendered.image ?: leaf.image
                } catch (e: CancellationException) { throw e } catch (_: Exception) { leaf.image }
            } else leaf.image ?: textPageImage(leaf.text, paper.font, request.layout)
            withContext(Dispatchers.Default) { styled(image, paper.tone, visual) }
        }) { exporting = false }
    }
    if (search) ReaderSearchSheet(model, item, file, count, request, { jumpTo = it }) { search = false }
    if (recap) ReaderRecap(model, item, file, current, count, paper.rtl, request) { recap = false }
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
                model.downloadActions(item, request).forEach { action ->
                    FormRow(action.title, onClick = { action.perform(); options = false }, chevron = false)
                }
            }
            SwitchFormatButton(model, item)
            if (model.local(item.id) != null && readerUsesTextLayout(ext))
                Box(Modifier.padding(horizontal = 20.dp)) { Secondary("Downloaded pages keep their original text size. Remove the download to reflow the text.") }
            if (visual) FormRow("Panel by panel", chevron = false) { IOSSwitch(guided, { guided = it }) }
            if (guided) Box(Modifier.padding(horizontal = 20.dp)) { Secondary("Tap either side or swipe to move. Pages without clear gutters appear in full.") }
            if (!guided) pick("Layout", same("Single", "Double", "Cover + pairs"), layout) {
                change(paper.copy(layout = it, automaticLayout = false))
            }
            if (!visual && (readerUsesTextLayout(ext) || ext.trim('.').equals("txt", true))) pick("Text size", listOf("14" to "S", "17" to "M", "20" to "L", "24" to "XL"), paper.font.toString()) { change(paper.copy(font = it.toInt())) }
            if (!guided && visual) pick("Page size", same("Fit page", "Fit width", "Enlarge"), paper.size) { change(paper.copy(size = it)) }
            pick("Paper", same("Original", "Warm", "Night"), paper.tone) { change(paper.copy(tone = it)) }
            pick("Translate text on the page", listOf("" to "Off") + translationLanguages.map { it to languageName(it) },
                paper.translateTo) { change(paper.copy(translateTo = it)) }
            if (translation != null && (visual || model.offline)) Box(Modifier.padding(horizontal = 20.dp)) { Secondary("Translated on this device. The first use may download the language.") }
            pick("Page turn", listOf("flip" to "Curl", "fade" to "Fade", "none" to "Instant"), turn) { change(paper.copy(turn = it)) }
            pick("Direction", listOf("no" to "Left to right", "yes" to "Right to left"), if (paper.rtl) "yes" else "no") { change(paper.copy(rtl = it == "yes")) }
            FormRow("Tap edges to turn", chevron = false) { IOSSwitch(paper.edges, { change(paper.copy(edges = it)) }) }
            FormRow("Preload pages", chevron = false) { IOSSwitch(paper.preload, { change(paper.copy(preload = it)) }) }
            if (shown.isNotEmpty()) FormRow("Save or share panel", onClick = { exporting = true; options = false })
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
