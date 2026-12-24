package me.febsho.aiobooks.feature.library

import android.content.Intent
import android.graphics.Bitmap
import android.os.SystemClock
import android.net.Uri
import androidx.compose.runtime.*
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.datasource.HttpDataSource
import androidx.media3.datasource.okhttp.OkHttpDataSource
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.session.MediaSession
import java.io.ByteArrayOutputStream
import java.time.Instant
import kotlinx.coroutines.*
import kotlinx.coroutines.Job
import me.febsho.aiobooks.core.*
import me.febsho.aiobooks.kit.*

/** Audio engine of one signed-in account. The queue holds one media item per file. */
class PlaybackController {
    var current by mutableStateOf<LibraryItem?>(null)
        private set
    var reading by mutableStateOf<LibraryItem?>(null)
    private var lastWasAudio by mutableStateOf(false)
    val accessory get() = if (playing || lastWasAudio) current ?: reading else reading ?: current
    fun preferReading() { lastWasAudio = false }
    var readPage by mutableIntStateOf(0)
    var state = PlayerState(0)
        private set
    /** Bumped whenever [state] changes, so readers of the plain object recompose. */
    var revision by mutableIntStateOf(0)
        private set
    var location by mutableStateOf(PlaybackLocation(0, 0.0))
        private set
    var duration by mutableDoubleStateOf(0.0)
        private set
    var playing by mutableStateOf(false)
        private set
    var status by mutableStateOf("")
        private set
    var timer by mutableIntStateOf(0)
        private set
    var recovery by mutableStateOf<SleepRecovery?>(null)
        private set
    private var timerStart: PlaybackLocation? = null
    private var chapterEnd: PlaybackLocation? = null
    private var shake: SleepShake? = null
    private var fading = false
    private var coverage: CoverageStore<ListeningCoverage>? = null
    private var heard: Pair<PlaybackLocation, Long>? = null
    var nextTitle by mutableStateOf<LibraryItem?>(null)
        private set
    val finishingChapter get() = revision.let { chapterEnd != null }

    private var model: AppModel? = null
    private var player: ExoPlayer? = null
    private var http: OkHttpDataSource.Factory? = null
    var skipSilence by mutableStateOf(false)
        private set

    fun changeSkipSilence(enabled: Boolean) {
        skipSilence = enabled
        model?.theme?.let { it.prefs = it.prefs.copy(skipSilence = enabled) }
        player?.skipSilenceEnabled = enabled
    }
    private val clock = ActivityClock()
    private var lastSave = 0L
    private var pausedAt = 0L
    private var loading: Job? = null
    var pendingSave: Job? = null
        private set

    val skip get() = model?.theme?.prefs?.skip?.toIntOrNull()?.takeIf { it in 1..3600 } ?: 15
    val index get() = state.timeline?.chapterIndex(location) ?: location.file
    val sections get() = state.timeline?.chapters?.size ?: state.fileCount
    val speed get() = revision.let { state.speed }
    fun title(i: Int): String = state.timeline?.chapterTitle(i, current?.title.orEmpty()) ?: "Part ${i + 1}"
    fun section(i: Int) = state.section(i, duration)

    fun attach(model: AppModel) {
        this.model = model
        skipSilence = model.theme.prefs.skipSilence ?: model.app.storage.getBoolean("aio.skipSilence", false)
    }

    suspend fun run() {
        var count = 0
        try {
            while (true) {
                delay(250)
                count++
                if (current != null) tick(trackTime = count % 20 == 0)
                if (count % 240 == 0 && model?.active == true) model?.scope?.launch {
                    if (model?.offline == true) model?.refreshLibrary() else model?.pullPositions()
                }
            }
        } finally {
            dispose()
            reading = null
        }
    }

    private fun tick(trackTime: Boolean) {
        val model = model ?: return
        val p = player ?: return
        if (p.playbackState == Player.STATE_READY) {
            location = PlaybackLocation(p.currentMediaItemIndex, p.currentPosition / 1000.0)
            duration = p.duration.takeIf { it != C.TIME_UNSET }?.let { it / 1000.0 } ?: duration
            coverage?.let { it.value = it.value.track(location.file, duration) }
        }
        if (trackTime && playing) model.record {
            clock.tick(current.takeIf { playing }, false, p.playbackState == Player.STATE_READY,
                null, true, false, it)
        }
        if (p.isPlaying) captureAudio(location) else heard = null
        val sleep = state.sleepTimer
        val remaining = when (sleep) {
            is PlayerState.SleepTimer.deadline -> (sleep.date.toEpochMilli() - System.currentTimeMillis()) / 1000.0
            PlayerState.SleepTimer.endOfTrack -> {
                val end = chapterEnd ?: PlaybackLocation(location.file, duration)
                val timeline = state.timeline
                when {
                    timeline != null -> timeline.elapsed(end) - timeline.elapsed(location)
                    end.file == location.file -> end.seconds - location.seconds
                    end.file < location.file -> 0.0
                    else -> Double.POSITIVE_INFINITY
                }
            }
            else -> null
        }
        if (remaining != null && remaining.isFinite()) {
            timer = kotlin.math.ceil(remaining).toInt().coerceAtLeast(0)
            if (playing && remaining <= 8) {
                fading = true
                p.volume = volume * (remaining / 8).toFloat().coerceIn(0f, 1f)
            }
            if (remaining <= 0.0) fallAsleep()
        }
        if (playing && System.currentTimeMillis() - lastSave > 10_000) remember()
    }

    private fun captureAudio(at: PlaybackLocation) {
        val now = SystemClock.elapsedRealtime()
        val previous = heard
        heard = at to now
        if (previous == null || state.fileCount <= 0) return
        val store = coverage ?: return
        if (at.file == previous.first.file) {
            val span = audioInterval(previous.first.seconds, at.seconds, (now - previous.second) / 1000.0, state.speed) ?: return
            store.value = store.value.hear(at.file, span)
        } else if (at.file == previous.first.file + 1) {
            val end = store.value.durations[previous.first.file] ?: return
            val span = audioInterval(previous.first.seconds, end + at.seconds,
                (now - previous.second) / 1000.0, state.speed) ?: return
            store.value = store.value.hear(previous.first.file, Coverage.Span(span.start, end))
                .hear(at.file, Coverage.Span(0.0, at.seconds))
        }
    }

    private fun fallAsleep() {
        timerStart?.let { keep(SleepRecovery(it, location)) }
        pause()
        sleep(0)
        status = "Sleep timer ended"
        timer = 0
        revision++
    }

    fun start(item: LibraryItem) {
        if (item.files.isEmpty()) return
        select(item, autoplay = true)
        model?.app?.let { app -> runCatching { app.startService(Intent(app, PlaybackService::class.java)) } }
    }

    private fun select(item: LibraryItem, autoplay: Boolean) {
        val model = model ?: return
        lastWasAudio = true
        model.record { it.record(item) }
        if (current?.id == item.id) {
            if (autoplay && !playing && recovery == null) play()
            return
        }
        stop()
        current = item
        nextTitle = null
        coverage = CoverageStore(model, item, "audioCoverage", ListeningCoverage.serializer(), ListeningCoverage())
        state = PlayerState(item.files.size)
        state.setSpeed(model.preferences.value<TitleSettings>("title.${item.id}")?.speed
            ?: model.theme.prefs.speed.toDoubleOrNull() ?: 1.0)
        revision++
        val mark = model.positions[item.id]
        location = state.resume(mark)
        volume = model.app.storage.getFloat("aio.volume", 1f)
        recovery = recoveryKey?.let { model.app.storage.getString(it, null) }
            ?.let { runCatching { kitJson.decodeFromString(SleepRecovery.serializer(), it) }.getOrNull() }
        markAwake()
        if (autoplay) prepare(true)
        loading = model.scope.launch {
            val tracks = try {
                model.local(item.id)?.timeline()?.tracks ?: if (model.offline) emptyList() else
                    kotlinx.coroutines.withTimeoutOrNull(30_000) { model.client.timeline(item.id).tracks }.orEmpty()
            } catch (e: CancellationException) { throw e } catch (e: Exception) { model.expired(e); emptyList() }
            if (current?.id != item.id) return@launch
            val speed = state.speed
            this@PlaybackController.tracks = tracks
            coverage?.let { store ->
                tracks.forEachIndexed { index, track -> if (track != null) store.value = store.value.track(index, track.duration) }
            }
            val next = PlayerState(item.files.size, tracks)
            next.setSpeed(speed)
            next.setSleepTimer(state.sleepTimer)
            // Chapters stored in the files win over generated file names; official ones over both.
            BookChapters.embedded(tracks.filterNotNull())?.takeIf { tracks.all { it != null } }?.let(next::setChapters)
            state = next
            revision++
            next.timeline?.let { timeline -> findChapters(model, item, timeline.duration) }
            val before = model.positions[item.id]?.at ?: 0L
            model.syncPositionsQuietly(item.id)
            val latest = model.positions[item.id]
            if (current?.id == item.id && latest != null && latest.at > before && latest.at > (mark?.at ?: 0L)) adopt(latest)
        }
    }

    var chapterSource by mutableStateOf("")
        private set

    private suspend fun findChapters(model: AppModel, item: LibraryItem, length: Double) {
        chapterSource = ""
        val file = ChapterLookup.file(model, item, length)
        val cached = ChapterLookup.read(file)
        cached?.let { apply(it) }
        if (cached?.manual != true && ChapterLookup.enabled(model)) model.scope.launch {
            val found = ChapterLookup.online(item, length) ?: return@launch
            if (current?.id != item.id) return@launch
            apply(found)
            ChapterLookup.save(file, found)
        }
    }

    private fun apply(cache: ChapterCache) {
        state.setChapters(cache.cuts)
        chapterSource = cache.source
        revision++
    }

    suspend fun chooseEdition(edition: BookChapters.Edition) {
        val model = model ?: return
        val item = current ?: return
        val length = state.timeline?.duration ?: return
        val (result, _) = ChapterLookup.chapters(edition, length, true)
        if (current?.id != item.id) return
        apply(result)
        ChapterLookup.save(ChapterLookup.file(model, item, length), result)
    }

    private suspend fun AppModel.syncPositionsQuietly(id: String) {
        if (offline) return
        try { withTimeoutOrNull(5000) { syncPositions(id) } }
        catch (e: CancellationException) { throw e } catch (e: Exception) { expired(e) }
    }

    internal fun engine(): ExoPlayer {
        player?.let { return it }
        val model = checkNotNull(model)
        val http = OkHttpDataSource.Factory(model.endpoint.transport)
        this.http = http
        val engine = ExoPlayer.Builder(model.app)
            .setMediaSourceFactory(DefaultMediaSourceFactory(DefaultDataSource.Factory(model.app, http)))
            .setAudioAttributes(AudioAttributes.Builder().setUsage(C.USAGE_MEDIA)
                .setContentType(C.AUDIO_CONTENT_TYPE_SPEECH).build(), true)
            .setHandleAudioBecomingNoisy(true).setWakeMode(C.WAKE_MODE_NETWORK)
            .setSeekBackIncrementMs(skip * 1000L).setSeekForwardIncrementMs(skip * 1000L).build()
        engine.skipSilenceEnabled = skipSilence
        engine.addListener(object : Player.Listener {
            override fun onPlayWhenReadyChanged(playWhenReady: Boolean, reason: Int) {
                if (playing == playWhenReady) return
                playing = playWhenReady
                model.widget.update(model)
                if (playWhenReady) {
                    clock.audioStarted(Instant.now())
                    val hour = java.time.LocalTime.now().hour
                    if (state.sleepTimer == PlayerState.SleepTimer.off) {
                        defaultSleepMinutes(model?.theme?.prefs?.sleep, hour)?.let(::sleep)
                    }
                }
                if (!playWhenReady) {
                    if (!pausingHere && reason == Player.PLAY_WHEN_READY_CHANGE_REASON_USER_REQUEST) remotePause()
                    paused()
                }
            }
            override fun onPlaybackStateChanged(value: Int) {
                status = if (value == Player.STATE_BUFFERING) "Loading …" else ""
                if (value == Player.STATE_ENDED) {
                    val wasPlaying = playing && engine.playWhenReady && heard != null
                    if (wasPlaying) captureAudio(PlaybackLocation(engine.currentMediaItemIndex, engine.currentPosition / 1000.0))
                    val finished = coverage?.value?.finished(state.fileCount, wasPlaying) == true
                    playing = false
                    engine.pause()
                    if (finished) current?.let { item ->
                        model.saved.mark(item, true)
                        nextTitle = nextInSeries(item, model.works.collapse(model.library.filter { !model.saved.isFinished(it) && (!model.offline || model.local(it.id) != null) }))
                        if (nextTitle != null && model.router.media == null)
                            model.toast = "Finished ${item.title}. The next title is in the player."
                    }
                    remember(finished = finished)
                    model.widget.update(model)
                }
            }
            override fun onMediaItemTransition(mediaItem: MediaItem?, reason: Int) {
                if (reason == Player.MEDIA_ITEM_TRANSITION_REASON_AUTO &&
                    state.sleepTimer == PlayerState.SleepTimer.endOfTrack &&
                    (chapterEnd == null || chapterEnd!!.file < engine.currentMediaItemIndex)) fallAsleep()
                if (mediaItem != null) location = PlaybackLocation(engine.currentMediaItemIndex, engine.currentPosition / 1000.0)
            }
            override fun onPositionDiscontinuity(oldPosition: Player.PositionInfo, newPosition: Player.PositionInfo, reason: Int) {
                if (reason != Player.DISCONTINUITY_REASON_AUTO_TRANSITION) heard = null
            }
            override fun onPlayerError(error: PlaybackException) {
                playing = false
                val causes = generateSequence<Throwable>(error) { it.cause?.takeUnless { cause -> cause === it } }.take(8)
                if (causes.any { it is HttpDataSource.InvalidResponseCodeException && it.responseCode == 401 })
                    model.expired(ClientError.unauthorized())
                status = if (model.offline) "Audio unavailable offline." else "Audio unavailable. Check the file format or try again."
                model.widget.update(model)
            }
        })
        player = engine
        return engine
    }

    private fun queue(item: LibraryItem): List<MediaItem> {
        val model = checkNotNull(model)
        val local = model.local(item.id)
        val cookie = if (local == null && item.files.isNotEmpty())
            model.client.mediaRequest(item.id, 0, null).header("Cookie") else null
        http?.setDefaultRequestProperties(cookie?.let { mapOf("Cookie" to it) }.orEmpty())
        val art = model.covers.cached(item.cover)?.asAndroidBitmap()?.let { bitmap ->
            ByteArrayOutputStream().also { bitmap.compress(Bitmap.CompressFormat.JPEG, 85, it) }.toByteArray()
        }
        val metadata = MediaMetadata.Builder().setTitle(item.title).setArtist(item.author)
            .setArtworkData(art, MediaMetadata.PICTURE_TYPE_FRONT_COVER).setIsPlayable(true).setIsBrowsable(false)
            .setMediaType(MediaMetadata.MEDIA_TYPE_AUDIO_BOOK).build()
        return item.files.indices.map { file ->
            val uri = local?.audio(file)?.let(Uri::fromFile)
                ?: Uri.parse(model.client.mediaRequest(item.id, file, null).url.toString())
            MediaItem.Builder().setUri(uri).setMediaId("${item.id}/$file").setMediaMetadata(metadata).build()
        }
    }

    private fun configure(engine: ExoPlayer) {
        engine.setPlaybackSpeed(state.speed.toFloat())
        engine.setSeekBackIncrementMs(skip * 1000L)
        engine.setSeekForwardIncrementMs(skip * 1000L)
        engine.volume = volume
    }

    private fun prepare(autoplay: Boolean) {
        val item = current ?: return
        val engine = engine()
        configure(engine)
        val resume = location
        engine.setMediaItems(queue(item), resume.file, (resume.seconds * 1000).toLong())
        engine.prepare()
        engine.playWhenReady = autoplay
    }

    internal fun selectFromCar(item: LibraryItem): MediaSession.MediaItemsWithStartPosition {
        val engine = engine()
        val resume = if (current?.id == item.id && engine.mediaItemCount > 0) {
            PlaybackLocation(engine.currentMediaItemIndex, engine.currentPosition / 1000.0)
        } else {
            select(item, autoplay = false)
            location
        }
        val router = model?.router
        if (router?.media?.item?.kind == BookKind.audio && router.media?.item?.id != item.id)
            router.media = MediaPresentation(item)
        configure(engine)
        return MediaSession.MediaItemsWithStartPosition(queue(item), resume.file, (resume.seconds * 1000).toLong())
    }

    fun useDownload(id: String) {
        val active = model ?: return
        if (current?.id != id) return
        if (active.offline && active.local(id) == null) {
            pause()
            status = "Connect to keep listening."
        } else prepare(playing)
    }

    fun play() {
        val engine = player ?: return
        lastWasAudio = true
        dismissRecovery()
        markAwake()
        // Step back a little after a longer pause, as chosen in settings.
        val back = model?.theme?.prefs?.rewind?.toIntOrNull() ?: 0
        if (back > 0 && pausedAt > 0 && System.currentTimeMillis() - pausedAt > 30_000) seekBy(-back.toDouble())
        pausedAt = 0
        if (engine.playbackState == Player.STATE_IDLE) engine.prepare()
        engine.play()
    }
    fun pause() {
        pausingHere = true
        player?.pause()
        pausingHere = false
    }
    fun toggle() { markAwake(); if (playing) pause() else play() }

    private fun paused() {
        pausedAt = System.currentTimeMillis()
        val model = model ?: return
        val item = current
        model.record { clock.audioPaused(item, true, it) }
        remember()
    }

    fun seek(target: PlaybackLocation) {
        if (target.file !in 0 until state.fileCount) return
        heard = null
        location = target
        markAwake()
        player?.seekTo(target.file, (target.seconds * 1000).toLong())
        remember()
    }
    fun seekBy(seconds: Double) = seek(state.seek(location, seconds, duration))
    fun scrub(seconds: Double) { state.scrub(index, seconds, duration)?.let(::seek) }
    fun jump(section: Int) { state.scrub(section, 0.0, duration)?.let(::seek) }

    fun speed(value: Double) {
        if (value !in PlayerState.speeds) return
        state.setSpeed(value)
        current?.let { item ->
            val preferences = model?.preferences ?: return@let
            val key = "title.${item.id}"
            preferences.put(key, (preferences.value<TitleSettings>(key) ?: TitleSettings()).copy(speed = value))
        }
        player?.setPlaybackSpeed(state.speed.toFloat())
        revision++
    }

    /** A positive value sets a countdown. A negative value stops at the current chapter boundary. */
    fun sleep(minutes: Int) {
        state.setSleepTimer(when {
            minutes > 0 -> PlayerState.SleepTimer.deadline(Instant.now().plusSeconds(minutes * 60L))
            minutes < 0 -> PlayerState.SleepTimer.endOfTrack
            else -> PlayerState.SleepTimer.off
        })
        if (minutes != 0 && shake == null) shake = model?.app?.let { SleepShake(it, ::extendSleep) }
        if (minutes == 0) { shake?.close(); shake = null }
        chapterEnd = if (minutes < 0) {
            val timeline = state.timeline
            timeline?.chapters?.getOrNull(index + 1)?.location
                ?: if (timeline != null) PlaybackLocation(state.fileCount - 1,
                    timeline.duration - timeline.offsets.last()) else null
        } else null
        fading = false
        player?.volume = volume
        timerStart = location.takeIf { minutes != 0 }
        timer = maxOf(0, minutes * 60)
        revision++
    }

    fun extendSleep() {
        if (state.sleepTimer == PlayerState.SleepTimer.off) return
        val now = Instant.now()
        val base = (state.sleepTimer as? PlayerState.SleepTimer.deadline)?.date?.takeIf { it > now } ?: now
        chapterEnd = null
        state.setSleepTimer(PlayerState.SleepTimer.deadline(base.plusSeconds(5 * 60L)))
        fading = false
        player?.volume = volume
        status = "Sleep timer extended by 5 min"
        revision++
    }

    fun openNext() {
        val item = nextTitle ?: return
        nextTitle = null
        model?.router?.media = null
        model?.open(item)
    }

    private val recoveryKey get() = current?.let { "sleep.${model?.accountID}.${it.id}" }

    private fun keep(record: SleepRecovery) {
        recovery = record
        val key = recoveryKey ?: return
        model?.app?.storage?.edit()?.putString(key, kitJson.encodeToString(SleepRecovery.serializer(), record))?.apply()
    }

    fun dismissRecovery() {
        recovery = null
        recoveryKey?.let { model?.app?.storage?.edit()?.remove(it)?.apply() }
    }

    fun recover(minutesBack: Int? = null) {
        val offer = recovery ?: return
        val target = offer.target(state, minutesBack)
        dismissRecovery()
        seek(target)
        play()
    }

    private var awakeAt = System.currentTimeMillis()
    private var awake = PlaybackLocation(0, 0.0)
    private var pausingHere = false
    private fun markAwake() { awakeAt = System.currentTimeMillis(); awake = location }

    /** Earbuds pause with an ordinary command when the listener nods off; offer a way back after a long quiet stretch. */
    private fun remotePause() {
        val audio = model?.app?.getSystemService(android.media.AudioManager::class.java) ?: return
        val bluetooth = audio.getDevices(android.media.AudioManager.GET_DEVICES_OUTPUTS)
            .any { it.type == android.media.AudioDeviceInfo.TYPE_BLUETOOTH_A2DP || it.type == android.media.AudioDeviceInfo.TYPE_BLE_HEADSET }
        if (bluetooth && System.currentTimeMillis() - awakeAt >= 600_000) keep(SleepRecovery(awake, location, true))
    }

    var volume by mutableFloatStateOf(1f)
        private set
    fun volume(value: Float) {
        volume = value
        if (!fading) player?.volume = value
        model?.app?.storage?.edit()?.putFloat("aio.volume", value)?.apply()
    }

    private var tracks: List<AudioTrack?> = emptyList()

    fun useFileChapters() {
        val model = model ?: return
        val item = current ?: return
        val next = PlayerState(item.files.size, tracks)
        next.setSpeed(state.speed)
        next.setSleepTimer(state.sleepTimer)
        BookChapters.embedded(tracks.filterNotNull())?.takeIf { tracks.all { it != null } }?.let(next::setChapters)
        state = next
        chapterSource = "From your files"
        revision++
        next.timeline?.let { ChapterLookup.save(ChapterLookup.file(model, item, it.duration), ChapterCache(emptyList(), "From your files", true)) }
    }

    fun adopt(mark: Position) {
        if (playing || current == null) return
        location = state.resume(mark)
        player?.seekTo(location.file, (location.seconds * 1000).toLong())
    }

    private fun remember(finished: Boolean = false) {
        val model = model ?: return
        val item = current ?: return
        if (player?.playbackState == Player.STATE_IDLE) return
        lastSave = System.currentTimeMillis()
        coverage?.persist()
        var mark = state.progress(location, duration)
        if (finished) mark = mark.copy(done = 1.0, left = 0.0)
        val previous = pendingSave
        pendingSave = model.scope.launch {
            previous?.join()
            try {
                if (!model.progress.save(item.id, item.kind, mark)) return@launch
                model.refreshPositions()
                model.tracking.sync(item, mark, model)
                if (!model.offline) model.progress.flush()
            } catch (e: CancellationException) { throw e } catch (e: Exception) { model.expired(e) }
        }
    }

    internal fun dispose() {
        stop(save = false)
        player?.let { engine ->
            PlaybackService.detach(engine)
            engine.release()
        }
        player = null
        http = null
    }

    fun stop(save: Boolean = true) {
        if (save && current != null) remember()
        loading?.cancel()
        playing = false
        player?.let { engine ->
            pausingHere = true
            try {
                engine.pause()
                engine.stop()
                engine.clearMediaItems()
            } finally { pausingHere = false }
        }
        current = null
        nextTitle = null
        coverage?.persist()
        coverage = null
        heard = null
        state.setSleepTimer(PlayerState.SleepTimer.off)
        shake?.close()
        shake = null
        chapterEnd = null
        fading = false
        status = ""
        timer = 0
        recovery = null
        duration = 0.0
        location = PlaybackLocation(0, 0.0)
    }
}
