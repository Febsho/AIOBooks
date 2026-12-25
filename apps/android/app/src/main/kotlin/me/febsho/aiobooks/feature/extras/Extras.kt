package me.febsho.aiobooks.feature.extras

import androidx.compose.ui.zIndex
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.alpha
import android.content.ClipData
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Shader
import android.graphics.Typeface
import android.text.Layout
import android.text.StaticLayout
import android.text.TextPaint
import androidx.compose.animation.core.*
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.TransformOrigin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.rotate
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.FileProvider
import kotlinx.coroutines.*
import me.febsho.aiobooks.core.AppModel
import me.febsho.aiobooks.core.Cover
import me.febsho.aiobooks.design.*
import me.febsho.aiobooks.feature.settings.FieldShape
import me.febsho.aiobooks.feature.settings.fieldColors
import me.febsho.aiobooks.kit.*
import me.febsho.aiobooks.shell.*
import java.io.File
import java.time.LocalDate
import kotlin.math.abs
import kotlin.math.sin
import kotlin.random.Random

private val spark = Color(0xfff7bd83)

/** The numbers of a statistic run up from zero. */
@Composable
fun countingUp(value: String): String {
    val calm = LocalReducedMotion.current
    val progress = remember(value) { Animatable(if (calm) 1f else 0f) }
    LaunchedEffect(value) { progress.animateTo(1f, tween(900, easing = LinearOutSlowInEasing)) }
    return if (progress.value >= 1f) value
        else Regex("\\d+").replace(value) { ((it.value.toLongOrNull() ?: 0) * progress.value).toLong().toString() }
}

/** A short swell whenever [count] grows. */
@Composable
fun Modifier.popWhen(count: Int): Modifier {
    val calm = LocalReducedMotion.current
    val scale = remember { Animatable(1f) }
    var before by remember { mutableIntStateOf(count) }
    LaunchedEffect(count) {
        val grew = count > before
        before = count
        if (grew && !calm) {
            scale.animateTo(1.35f, tween(130))
            scale.animateTo(1f, spring(dampingRatio = .35f))
        }
    }
    return graphicsLayer { scaleX = scale.value; scaleY = scale.value }
}

/** Watches for a finished title, a new achievement and the daily goal, and lets confetti fall. */
@Composable
fun Celebrations(model: AppModel) {
    var party by remember { mutableIntStateOf(0) }
    val haptics = LocalHapticFeedback.current
    val calm = LocalReducedMotion.current
    fun celebrate(message: String) {
        model.toast = message
        party++
        haptics.performHapticFeedback(HapticFeedbackType.LongPress)
    }
    LaunchedEffect(model.accountID, model.router.media == null) {
        if (model.router.media != null) return@LaunchedEffect
        delay(2000)
        if (model.offline) return@LaunchedEffect
        val result = try { model.client.achievements(model.profile.key) }
        catch (e: CancellationException) { throw e } catch (_: Exception) { return@LaunchedEffect }
        val storage = model.app.storage
        val earned = result.achievements.filter { it.earned }
        // The first look only remembers what was already there.
        storage.getStringSet("aio.achievements.${model.accountID}", null)?.let { seen ->
            val fresh = earned.firstOrNull { it.id !in seen }
            if (result.finished > storage.getInt("aio.finished.${model.accountID}", 0)) celebrate("Finished. Well done!")
            else if (fresh != null) celebrate("New achievement: ${fresh.name}")
        }
        storage.edit().putStringSet("aio.achievements.${model.accountID}", earned.map { it.id }.toSet())
            .putInt("aio.finished.${model.accountID}", result.finished).apply()
    }
    val complete = model.titles.values.count { it.complete }
    var downloaded by remember(model.accountID) { mutableIntStateOf(-1) }
    LaunchedEffect(complete) {
        // Only a transfer that was running counts, not the list being read at start.
        if (downloaded >= 0 && complete > downloaded && model.transfers.isNotEmpty()) {
            model.toast = "Download finished"
            haptics.performHapticFeedback(HapticFeedbackType.LongPress)
        }
        downloaded = complete
    }
    val today = model.activityReport(ActivityHistory.Range.week, emptySet()).days.lastOrNull()?.totals?.seconds ?: 0.0
    val reached = model.goal > 0 && today >= model.goal * 60
    LaunchedEffect(reached) {
        val key = "aio.goalDay.${model.accountID}"
        val day = LocalDate.now().toString()
        if (reached && model.app.storage.getString(key, null) != day) {
            model.app.storage.edit().putString(key, day).apply()
            celebrate("Daily goal reached")
        }
    }
    if (party > 0 && !calm) key(party) { Confetti() }
}

@Composable
private fun Confetti() {
    val time = remember { Animatable(0f) }
    LaunchedEffect(Unit) { time.animateTo(2.4f, tween(2400, easing = LinearEasing)) }
    if (time.value >= 2.4f) return
    val bits = remember {
        List(130) { floatArrayOf(Random.nextFloat() * 2 - 1, .4f + Random.nextFloat() * 1.1f, Random.nextFloat() * 360, (it % 5).toFloat()) }
    }
    val colors = listOf(spark, Color(0xfff37c8f), Color(0xff8fd3c1), Color(0xff9db4ff), Color(0xffffe27a))
    Canvas(Modifier.fillMaxSize().clearAndSetSemantics {}) {
        val t = time.value
        bits.forEach { bit ->
            val x = size.width / 2 + bit[0] * size.width * .55f * minOf(1f, t * 1.4f)
            val y = size.height * .4f - bit[1] * size.height * .5f * t + size.height * .55f * t * t
            rotate(bit[2] + t * 340, Offset(x, y)) {
                drawRect(colors[bit[3].toInt()], Offset(x - 12, y - 7), Size(24f, 14f))
            }
        }
    }
}

@Composable
fun AchievementsCard(model: AppModel, streak: Int) {
    var achievements by remember { mutableStateOf<List<Achievement>>(emptyList()) }
    var sharing by remember { mutableStateOf(false) }
    var quotes by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    LaunchedEffect(model.accountID) {
        try {
            achievements = model.client.achievements(model.profile.key).achievements
            sharing = model.client.together(account = model.profile.key).share
        } catch (e: CancellationException) { throw e } catch (_: Exception) {}
    }
    if (quotes) QuotesSheet(model, null) { quotes = false }
    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            GlassButton({ quotes = true }) { Text("Quotes (${model.account.bookmarks.quotes.size})") }
            Spacer(Modifier.weight(1f))
            Text("Reading together", Modifier.padding(end = 8.dp))
            Switch(sharing, { value ->
                sharing = value
                scope.launch {
                    try { sharing = model.client.together(share = value, account = model.profile.key).share }
                    catch (e: CancellationException) { throw e }
                    catch (e: Exception) { sharing = !value; model.failure = e.message }
                }
            })
        }
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            Text("Achievements", Modifier.weight(1f), style = Theme.shelfHeading)
            if (streak > 0) Flame(streak)
        }
        BoxWithConstraints {
            val columns = (maxWidth / 150.dp).toInt().coerceIn(2, 6)
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                achievements.chunked(columns).forEach { row ->
                    Row(Modifier.fillMaxWidth().height(IntrinsicSize.Max), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        row.forEach { badge ->
                            Column(Modifier.weight(1f).fillMaxHeight()
                                .background(Color.White.copy(alpha = if (badge.earned) .14f else .05f), RoundedCornerShape(12.dp))
                                .padding(10.dp).semantics(mergeDescendants = true) {},
                                verticalArrangement = Arrangement.spacedBy(3.dp)) {
                                Text(badge.name, fontWeight = FontWeight.Bold, fontSize = 14.sp)
                                Secondary(badge.about)
                                LinearProgressIndicator({ badge.value.toFloat() / badge.goal }, Modifier.fillMaxWidth(), color = spark)
                                Secondary(if (badge.earned) "Earned" else "${badge.value} / ${badge.goal}")
                            }
                        }
                        repeat(columns - row.size) { Spacer(Modifier.weight(1f)) }
                    }
                }
            }
        }
        if (achievements.isEmpty()) Secondary("Achievements appear when the server is reachable.")
    }
}

@Composable
private fun Flame(streak: Int) {
    val grow = if (LocalReducedMotion.current) 1f else rememberInfiniteTransition(label = "flame")
        .animateFloat(.92f, 1.08f, infiniteRepeatable(tween(700), RepeatMode.Reverse), label = "flame").value
    Icon(Icons.Default.LocalFireDepartment, "$streak day streak",
        Modifier.size((24 + minOf(streak, 24)).dp).graphicsLayer { scaleX = grow; scaleY = 2 - grow },
        tint = Color(0xffff9f45))
}

/** Every saved quote, or those of one title with a field for a new one. */
@Composable
fun QuotesSheet(model: AppModel, draft: Bookmark?, onDismiss: () -> Unit) {
    var words by remember { mutableStateOf("") }
    val context = LocalContext.current
    val haptics = LocalHapticFeedback.current
    val scope = rememberCoroutineScope()
    val quotes = model.account.bookmarks.quotes.filter { draft == null || it.item == draft.item }
    BookSheet(onDismiss) {
        Column(Modifier.verticalScroll(rememberScrollState()).padding(horizontal = 20.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Heading("Quotes")
            if (draft != null) {
                TextField(words, { words = it.take(2000) }, Modifier.fillMaxWidth(), label = { Text("Type or paste a quote") },
                    minLines = 3, maxLines = 10, shape = FieldShape, colors = fieldColors())
                GlassButton({
                    val quote = words.trim()
                    if (quote.isNotEmpty()) {
                        model.account.change {
                            it.add(Bookmark(item = draft.item, file = draft.file, page = draft.page, count = draft.count,
                                label = draft.label, quote = quote, title = draft.title, author = draft.author))
                        }
                        haptics.performHapticFeedback(HapticFeedbackType.LongPress)
                        words = ""
                    }
                }, prominent = true) { Text("Save quote") }
            }
            if (quotes.isEmpty()) Secondary("No quotes yet.")
            quotes.forEach { quote ->
                key(quote.id) {
                    Column(Modifier.fillMaxWidth().background(Color.White.copy(alpha = .07f), RoundedCornerShape(12.dp)).padding(14.dp),
                        verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        Text(quote.quote, fontFamily = FontFamily.Serif, fontSize = 17.sp)
                        Secondary(listOf(quote.title, quote.author).filter { it.isNotEmpty() }.joinToString(" · "))
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            GlassButton({
                                scope.launch {
                                    try {
                                        val file = withContext(Dispatchers.IO) { picture(context.cacheDir, quote) }
                                        val uri = FileProvider.getUriForFile(context, "${context.packageName}.files", file)
                                        val send = Intent(Intent.ACTION_SEND).setType("image/png")
                                            .putExtra(Intent.EXTRA_STREAM, uri).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                        send.clipData = ClipData.newRawUri(null, uri)
                                        context.startActivity(Intent.createChooser(send, "Share quote"))
                                    } catch (e: CancellationException) { throw e } catch (e: Exception) { model.failure = e.message }
                                }
                            }) { Text("Share") }
                            GlassButton({ model.account.change { it.remove(quote.id) } }) { Text("Delete") }
                        }
                    }
                }
            }
        }
    }
}

/** The quote as a picture. It goes into the cache folder the app already shares pictures from. */
private fun picture(cache: File, quote: Bookmark): File {
    val bitmap = Bitmap.createBitmap(1080, 1350, Bitmap.Config.ARGB_8888)
    val canvas = android.graphics.Canvas(bitmap)
    canvas.drawRect(0f, 0f, 1080f, 1350f, Paint().apply {
        shader = LinearGradient(0f, 0f, 1080f, 1350f, 0xff2b1d33.toInt(), 0xff0e0e11.toInt(), Shader.TileMode.CLAMP)
    })
    val paint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply { typeface = Typeface.SERIF; color = 0xfff7bd83.toInt(); textSize = 220f }
    canvas.drawText("“", 90f, 260f, paint)
    paint.color = 0xfff5f5f5.toInt()
    var text: StaticLayout
    paint.textSize = 64f
    while (true) {
        text = StaticLayout.Builder.obtain(quote.quote, 0, quote.quote.length, paint, 880)
            .setAlignment(Layout.Alignment.ALIGN_NORMAL).setLineSpacing(0f, 1.3f).build()
        if (text.height <= 820 || paint.textSize <= 22f) break
        paint.textSize -= 4f
    }
    canvas.save()
    canvas.translate(100f, 300f)
    text.draw(canvas)
    canvas.restore()
    paint.typeface = Typeface.DEFAULT_BOLD
    paint.textSize = 36f
    canvas.drawText(quote.title.take(45), 100f, 1210f, paint)
    paint.typeface = Typeface.DEFAULT
    paint.textSize = 32f
    paint.color = 0xffaaa9b2.toInt()
    canvas.drawText(quote.author.take(50), 100f, 1260f, paint)
    val file = File(File(cache, "share").apply { mkdirs() }, "quote.png")
    file.outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
    return file
}

/** Others in the same title, as initials on a line. Empty unless both sides share. */
@Composable
fun TogetherLine(model: AppModel, item: String) {
    var readers by remember(item) { mutableStateOf<List<Fellow>>(emptyList()) }
    LaunchedEffect(item) {
        while (isActive) {
            if (!model.offline) try { readers = model.client.together(item, account = model.profile.key).readers }
            catch (e: CancellationException) { throw e } catch (_: Exception) {}
            delay(30_000)
        }
    }
    if (readers.isEmpty()) return
    BoxWithConstraints(Modifier.fillMaxWidth().height(24.dp)) {
        readers.forEach { reader ->
            val place by animateFloatAsState(reader.done.toFloat().coerceIn(0f, 1f), label = "reader")
            Box(Modifier.offset(x = (maxWidth - 22.dp) * place).size(22.dp).background(spark, CircleShape)
                .semantics { contentDescription = "${reader.name}, ${(reader.done * 100).toInt()} percent" },
                contentAlignment = Alignment.Center) {
                Text(reader.name.take(1).uppercase(), color = Color.Black, fontSize = 11.sp, fontWeight = FontWeight.Bold)
            }
        }
    }
}

/** Bars that move while something plays. They do not measure the sound. */
@Composable
fun SoundWave(playing: Boolean) {
    val moving = playing && !LocalReducedMotion.current
    var time by remember { mutableFloatStateOf(0f) }
    LaunchedEffect(moving) { while (moving) withFrameNanos { time = it / 1e9f % 3600f } }
    Canvas(Modifier.width(216.dp).height(28.dp).clearAndSetSemantics {}) {
        val step = size.width / 36
        repeat(36) { index ->
            val seed = (index * 37 % 17).toFloat()
            val height = if (moving) 4.dp.toPx() + (size.height - 4.dp.toPx()) * abs(sin(time * (2.2f + seed * .13f) + seed))
                else 4.dp.toPx()
            val x = step * index + step / 2
            drawLine(Color.White.copy(alpha = .45f), Offset(x, (size.height - height) / 2), Offset(x, (size.height + height) / 2),
                3.dp.toPx(), StrokeCap.Round)
        }
    }
}

/** The time left of the sleep timer, as a ring around the play button. */
@Composable
fun SleepRing(remaining: Double, running: Boolean, content: @Composable () -> Unit) {
    var full by remember { mutableStateOf(0.0) }
    var before by remember { mutableStateOf(0.0) }
    LaunchedEffect(remaining, running) {
        if (!running) full = 0.0 else if (remaining > full || remaining > before + 2) full = remaining
        before = remaining
    }
    Box(Modifier.drawWithContent {
        drawContent()
        if (running && full > 0) drawArc(spark, -90f, (360 * (remaining / full).coerceIn(0.0, 1.0)).toFloat(), false,
            style = Stroke(3.dp.toPx(), cap = StrokeCap.Round))
    }) { content() }
}

/** The cover swings open and a few pages turn before the reader shows. Manga turns the other way. */
@Composable
fun BookOpening(model: AppModel, item: LibraryItem, content: @Composable () -> Unit) {
    val calm = LocalReducedMotion.current
    val time = remember(item.id) { Animatable(0f) }
    LaunchedEffect(item.id) {
        delay(250) // the closed book is seen before it opens
        time.animateTo(OPENING_MS, tween(OPENING_MS.toInt(), easing = LinearEasing))
    }
    val manga = item.kind == BookKind.manga
    // Leaf 0 is the cover, then the pages. Each starts a moment after the one before.
    fun turn(leaf: Int) = FastOutSlowInEasing.transform(((time.value - leaf * 170f) / 460f).coerceIn(0f, 1f))
    Box(Modifier.fillMaxSize()) {
        content()
        if (!calm && time.value < OPENING_MS) BoxWithConstraints(Modifier.fillMaxSize()
            .graphicsLayer { alpha = ((OPENING_MS - time.value) / 250f).coerceIn(0f, 1f) }
            .background(Color(0xFF0B0B10)).clearAndSetSemantics {}, contentAlignment = Alignment.Center) {
            // Open, the book is two pages wide with the spine in the middle: all of it stays on the screen.
            val width = minOf(maxWidth * .46f, maxHeight * .4f, 320.dp)
            Box(Modifier.offset(x = width / (if (manga) -2 else 2)).width(width).height(IntrinsicSize.Min)) {
                // Sized by the cover, which also lies on top until it has turned.
                Box(Modifier.alpha(0f)) { model.Cover(item.cover, item.title, item.author, item.kind, Modifier.fillMaxWidth()) }
                BookPage(Modifier.matchParentSize(), item.kind)
                for (leaf in 0..OPENING_PAGES) {
                    val turned = turn(leaf)
                    val face = Modifier.matchParentSize()
                        // A landed leaf lies on top of the ones before it.
                        .zIndex(if (turned > .5f) 10f + leaf else (OPENING_PAGES + 1 - leaf).toFloat())
                        .graphicsLayer {
                            transformOrigin = TransformOrigin(if (manga) 1f else 0f, .5f)
                            rotationY = (if (manga) 168f else -168f) * turned
                            cameraDistance = 16 * density
                        }
                    if (leaf == 0) Box(face) { model.Cover(item.cover, item.title, item.author, item.kind, Modifier.fillMaxSize()) }
                    else BookPage(face, item.kind)
                }
            }
        }
    }
}

private const val OPENING_PAGES = 4
private const val OPENING_MS = 1750f

/** Pages show what is inside: black and white panels for manga, colored ones for comics, lines for books. */
@Composable
private fun BookPage(modifier: Modifier, kind: BookKind) = Canvas(modifier.clip(RoundedCornerShape(5.dp))) {
    val drawn = kind == BookKind.manga || kind == BookKind.comic
    drawRect(if (drawn) Color(0xFFFBFAF6) else Color(0xFFF6F1E4))
    if (!drawn) {
        var line = size.height * .1f
        while (line < size.height * .9f) {
            drawRect(Color(0xFFC9BFAA), Offset(size.width * .14f, line), Size(size.width * .72f, 1.dp.toPx()))
            line += 8.dp.toPx()
        }
        return@Canvas
    }
    val color = kind == BookKind.comic
    val unit = size.width / 100f
    val tall = size.height / 150f
    val ink = Color(0xFF151515)
    fun at(x: Float, y: Float) = Offset(x * unit, y * tall)
    fun panel(x: Float, y: Float, w: Float, h: Float, fill: Color) {
        drawRect(fill, at(x, y), Size(w * unit, h * tall))
        drawRect(ink, at(x, y), Size(w * unit, h * tall), style = Stroke(1.4f * unit))
    }
    fun figure(x: Float, y: Float, r: Float, fill: Color) {
        val body = Path().apply {
            moveTo((x - r * 1.7f) * unit, (y + r * 3) * tall)
            quadraticTo(x * unit, y * tall, (x + r * 1.7f) * unit, (y + r * 3) * tall)
            close()
        }
        drawPath(body, fill)
        drawPath(body, ink, style = Stroke(unit))
        drawCircle(fill, r * unit, at(x, y))
        drawCircle(ink, r * unit, at(x, y), style = Stroke(unit))
    }
    fun bubble(x: Float, y: Float) {
        drawOval(Color.White, at(x - 13, y - 8), Size(26 * unit, 16 * tall))
        drawOval(ink, at(x - 13, y - 8), Size(26 * unit, 16 * tall), style = Stroke(unit))
        for (row in -1..1) drawLine(Color.Gray, at(x - 8, y + row * 3), at(x + 8, y + row * 3), .8f * unit)
    }
    fun speed(x: Float, y: Float, w: Float) {
        for (row in 0..8) drawLine(Color.DarkGray, at(x, y + row * 4), at(x + w - row % 3 * 7, y + row * 4), .5f * unit)
    }
    panel(6f, 6f, 88f, 52f, if (color) Color(0xFF4EA3E8) else Color.White)
    if (color) {
        val burst = Path().apply {
            listOf(50f to 8f, 57f to 22f, 74f to 16f, 67f to 30f, 82f to 40f, 64f to 42f, 68f to 56f, 52f to 46f, 42f to 56f,
                40f to 42f, 24f to 44f, 36f to 32f, 24f to 20f, 40f to 22f).forEachIndexed { index, (x, y) ->
                if (index == 0) moveTo(x * unit, y * tall) else lineTo(x * unit, y * tall)
            }
            close()
        }
        drawPath(burst, Color(0xFFFFD33D))
        drawPath(burst, ink, style = Stroke(unit))
        figure(50f, 28f, 7f, Color(0xFFE8483F))
        bubble(20f, 16f)
    } else {
        speed(8f, 12f, 62f)
        figure(72f, 28f, 9f, Color.White)
        bubble(30f, 24f)
    }
    panel(6f, 62f, 40f, 40f, if (color) Color(0xFFEF5B4C) else Color(0xFFD8D8D8))
    figure(26f, 78f, 7f, if (color) Color(0xFF2F66C9) else Color.White)
    panel(50f, 62f, 44f, 40f, if (color) Color(0xFFFFD33D) else Color.White)
    if (color) { figure(72f, 78f, 7f, Color(0xFF3F9B57)); bubble(70f, 93f) }
    else { bubble(72f, 74f); figure(70f, 88f, 4f, Color(0xFF222222)) }
    panel(6f, 106f, 88f, 38f, if (color) Color(0xFF8C5BC7) else Color.White)
    figure(if (color) 28f else 24f, 118f, 8f, if (color) Color(0xFFFFB03A) else Color(0xFF444444))
    if (color) bubble(66f, 120f) else { speed(40f, 110f, 50f); bubble(72f, 126f) }
}
