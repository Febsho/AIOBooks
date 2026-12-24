package me.febsho.aiobooks.widget

import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import android.os.FileObserver
import java.io.File
import androidx.compose.runtime.*
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.glance.*
import androidx.glance.action.ActionParameters
import androidx.glance.action.actionParametersOf
import androidx.glance.action.clickable
import androidx.glance.appwidget.*
import androidx.glance.appwidget.action.ActionCallback
import androidx.glance.appwidget.action.actionRunCallback
import androidx.glance.appwidget.action.actionStartActivity
import androidx.glance.layout.*
import androidx.glance.text.*
import androidx.glance.unit.ColorProvider
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.callbackFlow
import kotlinx.coroutines.channels.awaitClose
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import me.febsho.aiobooks.R
import me.febsho.aiobooks.design.BookWindow
import me.febsho.aiobooks.core.BooksApp
import me.febsho.aiobooks.core.ContinueSnapshot
import me.febsho.aiobooks.core.ContinueWriter

class ContinueWidget(private val listening: Boolean = false) : GlanceAppWidget() {
    override val sizeMode = SizeMode.Exact

    override suspend fun provideGlance(context: Context, id: GlanceId) {
        val folder = File(context.noBackupFilesDir, "continue").apply { mkdirs() }
        val initial = withContext(Dispatchers.IO) { content(context) }
        provideContent {
            val feed = remember(folder) {
                callbackFlow {
                    val observer = object : FileObserver(folder, MOVED_TO or CLOSE_WRITE or DELETE) {
                        override fun onEvent(event: Int, path: String?) {
                            if (path == "books.json") launch(Dispatchers.IO) { trySend(content(context)) }
                        }
                    }
                    observer.startWatching()
                    trySend(withContext(Dispatchers.IO) { content(context) })
                    awaitClose { observer.stopWatching() }
                }
            }
            val data by feed.collectAsState(initial)
            val (books, art) = data
            val size = LocalSize.current
            val wide = BookWindow(size.width, size.height).wide
            val small = size.width < 220.dp
            val low = size.height < 120.dp
            val large = size.height >= 210.dp && size.width >= 220.dp
            val first = books.firstOrNull()
            val accent = Color.hsv(((first?.hue ?: .08) * 360).toFloat().coerceIn(0f, 360f), .38f, 1f)
            val pad = if (small || low) 10 else 14
            Column(GlanceModifier.fillMaxSize().background(ImageProvider(R.drawable.widget_surface)).cornerRadius(26.dp)
                .padding(pad.dp), verticalAlignment = Alignment.Vertical.CenterVertically) {
                val heading = if (listening) "Continue Listening" else "Continue Reading"
                if (first == null) {
                    Text(heading, maxLines = 1, style = label(accent, 13, FontWeight.Bold))
                    Text(if (listening) "Play an audiobook to see it here." else "Open a book, comic, or manga to see it here.",
                        modifier = GlanceModifier.padding(top = 6.dp).clickable(actionStartActivity(
                            Intent(context, me.febsho.aiobooks.shell.MainActivity::class.java))),
                        style = label(Color.White, 12))
                } else if (small) {
                    // Cover on top, like the small widget on iOS.
                    val cover = (size.height.value - pad * 2 - if (listening) 62 else 50).toInt().coerceIn(28, 96)
                    Row(GlanceModifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                        Jacket(first, art[first.token], cover, GlanceModifier.clickable(actionStartActivity(open(context, first))))
                        Spacer(GlanceModifier.defaultWeight())
                        if (listening) Control(first, "toggle", 38)
                    }
                    Column(GlanceModifier.fillMaxWidth().padding(top = 6.dp).clickable(actionStartActivity(open(context, first)))) {
                        Text(first.title, maxLines = 1, style = label(Color.White, 13, FontWeight.Bold))
                        Progress(first, accent)
                    }
                } else {
                    val others = if (large) books.drop(1).take(3) else emptyList()
                    val room = size.height.value - pad * 2 - if (others.isEmpty()) 0 else 92
                    val cover = room.toInt().coerceIn(44, if (wide) 160 else if (size.width >= 330.dp) 132 else 104)
                    Row(GlanceModifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                        Jacket(first, art[first.token], cover, GlanceModifier.clickable(actionStartActivity(open(context, first))))
                        Column(GlanceModifier.defaultWeight().padding(start = 12.dp)) {
                            Column(GlanceModifier.fillMaxWidth().clickable(actionStartActivity(open(context, first)))) {
                                if (cover >= 84) Text(heading, maxLines = 1, style = label(accent, 11, FontWeight.Bold))
                                Text(first.title, maxLines = if (cover >= 100 && !listening) 2 else 1,
                                    style = label(Color.White, 16, FontWeight.Bold))
                                if (cover >= 70) Text(first.author.ifBlank { first.format }, maxLines = 1, style = label(secondary, 12))
                                Progress(first, accent)
                            }
                            if (listening && cover >= 84) Row(GlanceModifier.padding(top = 6.dp),
                                verticalAlignment = Alignment.CenterVertically) {
                                Control(first, "back", 34)
                                Spacer(GlanceModifier.width(8.dp))
                                Control(first, "toggle", 38)
                                Spacer(GlanceModifier.width(8.dp))
                                Control(first, "forward", 34)
                            }
                        }
                        if (listening && cover < 84) Control(first, "toggle", 40)
                    }
                    if (others.isNotEmpty()) Row(GlanceModifier.fillMaxWidth().padding(top = 12.dp)) {
                        val tileCover = if (wide) 76 else 60
                        others.forEach { book ->
                            Row(GlanceModifier.defaultWeight().padding(end = 8.dp)
                                .clickable(actionStartActivity(open(context, book))), verticalAlignment = Alignment.CenterVertically) {
                                Jacket(book, art[book.token], tileCover)
                                Column(GlanceModifier.defaultWeight().padding(start = 8.dp)) {
                                    Text(book.title, maxLines = 2, style = label(Color.White, 11, FontWeight.Medium))
                                    Text("${book.percent}%", maxLines = 1, style = label(secondary, 11))
                                }
                            }
                        }
                    }
                }
            }
        }
    }
    private fun content(context: Context): Pair<List<ContinueSnapshot>, Map<String, Bitmap?>> {
        val books = ContinueSnapshot.read(context).filter { (it.format == "Audiobook") == listening }
        return books to books.take(4).associate { it.token to it.cover(context)?.let { f -> BitmapFactory.decodeFile(f.path) } }
    }

}

private val secondary = Color(0xffccc7ce)
private fun label(color: Color, size: Int, weight: FontWeight = FontWeight.Normal) =
    TextStyle(ColorProvider(color), size.sp, weight)

private fun open(context: Context, book: ContinueSnapshot) =
    Intent(Intent.ACTION_VIEW, Uri.parse(book.url), context, me.febsho.aiobooks.shell.MainActivity::class.java)

@Composable
private fun Jacket(book: ContinueSnapshot, bitmap: Bitmap?, height: Int, modifier: GlanceModifier = GlanceModifier) {
    val width = if (book.format == "Audiobook") height else (height * .69f).toInt()
    val frame = modifier.size(width.dp, height.dp).cornerRadius(10.dp)
    if (bitmap != null) Image(ImageProvider(bitmap), book.title, frame, contentScale = ContentScale.Crop)
    else Box(frame.background(Color(0xff3f394a)), contentAlignment = Alignment.Center) {
        Text(book.title.take(12), maxLines = 2, style = label(Color.White, 9, FontWeight.Bold))
    }
}

@Composable
private fun Progress(book: ContinueSnapshot, accent: Color) {
    Spacer(GlanceModifier.height(5.dp))
    LinearProgressIndicator(book.percent / 100f,
        GlanceModifier.fillMaxWidth().height(4.dp), ColorProvider(accent), ColorProvider(Color(0xff49444c)))
    Text(listOfNotNull("${book.percent}%", book.remaining).joinToString(" · "),
        modifier = GlanceModifier.padding(top = 3.dp), maxLines = 1, style = label(secondary, 11))
}

private val tokenKey = ActionParameters.Key<String>("title")
private val commandKey = ActionParameters.Key<String>("command")

@Composable
private fun Control(book: ContinueSnapshot, command: String, size: Int) {
    val (icon, name) = when {
        command == "back" -> R.drawable.widget_back to "Skip back"
        command == "forward" -> R.drawable.widget_forward to "Skip forward"
        book.playing -> R.drawable.widget_pause to "Pause"
        else -> R.drawable.widget_play to "Play"
    }
    Box(GlanceModifier.size(size.dp).background(ImageProvider(R.drawable.widget_button))
        .clickable(actionRunCallback<WidgetPlayback>(actionParametersOf(tokenKey to book.token, commandKey to command))),
        contentAlignment = Alignment.Center) {
        Image(ImageProvider(icon), name, GlanceModifier.size((size * .56f).dp))
    }
}

class WidgetPlayback : ActionCallback {
    override suspend fun onAction(context: Context, glanceId: GlanceId, parameters: ActionParameters) {
        val token = parameters[tokenKey] ?: return
        val command = parameters[commandKey] ?: return
        withContext(Dispatchers.Main.immediate) {
            val session = (context.applicationContext as BooksApp).session
            session.restore(Intent())
            val model = withTimeoutOrNull(9000) {
                snapshotFlow { session.model?.takeIf { it.libraryReady || it.library.isNotEmpty() } }
                    .first { it != null }
            } ?: return@withContext
            val item = model.playableAudio().find { ContinueWriter.token(model.accountID, it.id) == token } ?: return@withContext
            val playback = model.playback
            val selected = playback.current?.id == item.id
            if (!selected) playback.start(item)
            when (command) {
                "toggle" -> if (selected) playback.toggle()
                "back", "forward" -> {
                    if (!selected) withTimeoutOrNull(1800) { snapshotFlow { playback.duration }.first { it > 0 } }
                    playback.seekBy((if (command == "back") -1 else 1) * playback.skip.toDouble())
                }
            }
            model.widget.update(model)
        }
    }
}

class ContinueWidgetReceiver : GlanceAppWidgetReceiver() {
    override val glanceAppWidget: GlanceAppWidget = ContinueWidget()
}

class ListeningWidgetReceiver : GlanceAppWidgetReceiver() {
    override val glanceAppWidget: GlanceAppWidget = ContinueWidget(listening = true)
}
