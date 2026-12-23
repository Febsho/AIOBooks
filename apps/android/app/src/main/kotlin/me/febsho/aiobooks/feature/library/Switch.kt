package me.febsho.aiobooks.feature.library

import android.Manifest
import android.content.pm.PackageManager
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.*
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.*
import me.febsho.aiobooks.core.*
import me.febsho.aiobooks.design.*
import me.febsho.aiobooks.kit.*
import me.febsho.aiobooks.shell.*

/** Finds where the narration and the printed pages meet. */
private class HandoffSearch(
    val model: AppModel, val audio: OfflineTitle, val book: LibraryItem, val reading: Boolean,
    val status: (String) -> Unit,
) {
    var estimate = Position()

    suspend fun find(): Position {
        val tracks = audio.timeline().tracks
        val player = PlayerState(audio.item.files.size, tracks)
        val timeline = player.timeline ?: throw HandoffSpeech.Unavailable()
        if (book.files.isEmpty()) throw HandoffSpeech.Unavailable()
        if (reading) {
            val playback = model.playback
            val location = if (playback.current?.id == audio.item.id) playback.location
                else player.resume(model.positions[audio.item.id])
            estimate = Position(done = timeline.elapsed(location) / timeline.duration)
        }
        val source = model.positions[book.id] ?: Position()
        val files = book.files.size
        val file = if (reading) minOf(files - 1, (estimate.done * files).toInt())
            else ReaderProgress.resumeFile(source, files)
        val local = model.local(book.id)
        val paper = ReaderPaper.load(model, BookKind.ebook)
        suspend fun page(index: Int): ReaderPage {
            currentCoroutineContext().ensureActive()
            if (local != null) return local.page(file, index)
            // A stable reference layout. ReaderProgress remaps the fraction on reflow.
            val ext = book.files[file].ext.lowercase().trim('.')
            val layout = if (ext in listOf("epub", "mobi", "fb2")) "390x844x${paper.font}" else null
            return model.client.readerPage(book.id, file, index, ReaderOptions(inline = false, layout = layout))
        }
        val first = page(0)
        val count = first.count
        if (count !in 1..100000) throw HandoffSpeech.NoMatch()
        val target = ReaderProgress.resumePage(source, file, files, count)
        val pageDuration = timeline.duration / files / count
        val base = file * timeline.duration / files
        var time = if (reading) timeline.duration * estimate.done else base + target * pageDuration
        if (!reading) estimate = player.progress(timeline.location(time), 0.0)
        val language = listOf(audio.item.language, audio.item.facets["language"], book.language, book.facets["language"])
            .firstNotNullOfOrNull { it?.trim()?.ifEmpty { null } }
        val code = catalogCode(language)
        val texts = mutableMapOf(0 to first.text)
        val attempts = if (reading) 1 else 4
        for (attempt in 1..attempts) {
            currentCoroutineContext().ensureActive()
            status("Transcribing on device ($attempt of $attempts)…")
            val point = timeline.location(time)
            val url = audio.audio(point.file) ?: throw HandoffSpeech.Unavailable()
            val speech = HandoffSpeech.transcribe(model.app, url, point.seconds, code ?: language)
            status("Finding the passage…")
            val center = minOf(count - 1, maxOf(0, ((time - base) / pageDuration).toInt()))
            val nearby = mutableMapOf<Int, String>()
            var match: FormatHandoff.Hit? = null
            for (radius in 0..16) {
                for (index in if (radius == 0) listOf(center) else listOf(center - radius, center + radius)) {
                    if (index !in 0 until count) continue
                    nearby[index] = texts.getOrPut(index) { page(index).text }
                }
                if (radius == 2 || radius == 6 || radius == 16) {
                    match = FormatHandoff.locate(speech, point.seconds, nearby)
                    if (match != null || nearby.size == count) break
                }
            }
            val hit = match ?: break
            if (reading) return ReaderProgress.position(file, files, hit.page, count)
            if (hit.page == target) return player.progress(PlaybackLocation(point.file, hit.seconds), 0.0)
            time = (time + hit.correction(target, pageDuration)).coerceIn(0.0, timeline.duration)
        }
        throw HandoffSpeech.NoMatch()
    }
}

private val languageCodes = mapOf("english" to "en", "german" to "de", "french" to "fr", "spanish" to "es",
    "italian" to "it", "dutch" to "nl", "portuguese" to "pt", "japanese" to "ja", "chinese" to "zh",
    "korean" to "ko", "russian" to "ru", "polish" to "pl", "swedish" to "sv")

private fun catalogCode(name: String?) = languageCodes[name?.lowercase()]

/** Opens the other format of the same book at the passage you are on. */
@Composable
fun SwitchFormatButton(model: AppModel, item: LibraryItem) {
    val other = FormatHandoff.counterpart(item, model.library) ?: return
    val reading = item.kind == BookKind.audio
    val audio = if (reading) item else other
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var work by remember { mutableStateOf<kotlinx.coroutines.Job?>(null) }
    var status by remember { mutableStateOf("") }
    var estimate by remember { mutableStateOf<Position?>(null) }
    var offering by remember { mutableStateOf(false) }

    // Runs on the app scope from here: opening the other format dismisses this view.
    fun open(position: Position) = model.scope.launch {
        if (model.offline && model.local(other.id) == null) {
            model.toast = "Connect to open this book."
            return@launch
        }
        try {
            model.progress.save(other.id, other.kind, position)
            model.refreshPositions()
        } catch (e: CancellationException) { throw e } catch (e: Exception) { model.report(e); return@launch }
        if (model.router.media != null) {
            model.router.media = null
            delay(450)
        }
        val player = model.playback
        if (other.kind == BookKind.audio && player.current?.id == other.id) player.stop(save = false)
        model.open(other)
    }

    fun begin(local: OfflineTitle) {
        val player = model.playback
        if (reading && player.current?.id == item.id) player.pause()
        status = "Checking the book…"
        work = scope.launch {
            val search = HandoffSearch(model, local, if (reading) other else item, reading) { status = it }
            search.estimate = Position(done = (model.positions[item.id]?.done ?: 0.0).coerceIn(0.0, 1.0))
            try {
                open(search.find())
                work = null
            } catch (e: CancellationException) {
                if (e !is TimeoutCancellationException) throw e
                work = null
                status = "The audio or page text couldn’t be analyzed on this device."
                estimate = search.estimate
                offering = true
            } catch (e: Exception) {
                work = null
                if (model.expired(e)) return@launch
                status = when (e) {
                    is HandoffSpeech.Unavailable -> "On-device transcription is unavailable for this book or device."
                    is HandoffSpeech.NoMatch -> "There wasn’t a clear text match."
                    else -> "The audio or page text couldn’t be analyzed on this device."
                }
                estimate = search.estimate
                offering = true
            }
        }
    }

    // Android's recognizer needs the microphone permission even when it reads from a file.
    var pending by remember { mutableStateOf<OfflineTitle?>(null) }
    val permission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        if (granted) pending?.let { begin(it) }
        else model.toast = "Allow audio recording to match passages on this device."
        pending = null
    }

    Column(Modifier.padding(horizontal = 20.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        val local = model.local(audio.id)
        if (local != null) {
            if (work != null) {
                Secondary(status)
                GlassButton({ work?.cancel(); work = null }) { Text("Cancel") }
            } else GlassButton({
                if (context.checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED)
                    begin(local)
                else { pending = local; permission.launch(Manifest.permission.RECORD_AUDIO) }
            }) { Text(if (reading) "Switch to E-Book" else "Switch to Audiobook") }
        } else {
            Text("Download the audiobook to switch formats.", color = androidx.compose.ui.graphics.Color.White)
            model.fractions[audio.id]?.let { LinearProgressIndicator({ it.toFloat() }, Modifier.fillMaxWidth()) }
            model.downloadActions(audio).forEach { action -> GlassButton({ action.perform() }) { Text(action.title) } }
        }
    }
    if (offering) ConfirmationDialog("Couldn’t confirm the passage",
        "$status Switch using the approximate position instead?",
        listOf(BookAction("Use Estimate") { estimate?.let { open(it) } }),
        onDismiss = { offering = false })
}
