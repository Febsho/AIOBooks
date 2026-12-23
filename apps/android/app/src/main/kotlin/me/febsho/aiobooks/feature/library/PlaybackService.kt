package me.febsho.aiobooks.feature.library

import android.app.PendingIntent
import android.content.Intent
import android.os.Process
import androidx.compose.runtime.snapshotFlow
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.session.LibraryResult
import androidx.media3.session.MediaLibraryService
import androidx.media3.session.MediaSession
import com.google.common.collect.ImmutableList
import com.google.common.util.concurrent.Futures
import com.google.common.util.concurrent.ListenableFuture
import com.google.common.util.concurrent.SettableFuture
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.first
import me.febsho.aiobooks.core.AppModel
import me.febsho.aiobooks.core.BooksApp
import me.febsho.aiobooks.kit.LibraryItem
import me.febsho.aiobooks.shell.MainActivity

private const val ROOT = "root"
private const val CONTINUE = "continue"
private const val LIBRARY = "library"

class PlaybackService : MediaLibraryService() {
    private val app get() = application as BooksApp
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private lateinit var idle: ExoPlayer
    private lateinit var librarySession: MediaLibrarySession

    override fun onCreate() {
        super.onCreate()
        idle = ExoPlayer.Builder(this).build()
        librarySession = MediaLibrarySession.Builder(this, idle, Browse())
            .setSessionActivity(PendingIntent.getActivity(this, 0, Intent(this, MainActivity::class.java),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT))
            .build()
        instance = this
        addSession(librarySession)
        app.session.restore(Intent())
        scope.launch {
            snapshotFlow {
                val model = app.session.model
                Triple(model, model?.continuingAudio().orEmpty(), model?.playableAudio().orEmpty())
            }.collect { (model, recent, books) ->
                bind(model)
                librarySession.notifyChildrenChanged(CONTINUE, recent.size, null)
                librarySession.notifyChildrenChanged(LIBRARY, books.size, null)
            }
        }
    }

    override fun onDestroy() {
        instance = null
        scope.cancel()
        librarySession.release()
        idle.release()
        super.onDestroy()
    }

    override fun onGetSession(controllerInfo: MediaSession.ControllerInfo): MediaLibrarySession? =
        librarySession.takeIf {
            controllerInfo.uid == Process.myUid() || controllerInfo.isTrusted ||
                it.isAutoCompanionController(controllerInfo) || it.isAutomotiveController(controllerInfo) ||
                it.isMediaNotificationController(controllerInfo)
        }

    private fun bind(model: AppModel?) {
        val engine = model?.takeIf { it.active }?.playback?.engine() ?: idle
        if (librarySession.player !== engine) librarySession.setPlayer(engine)
    }

    private suspend fun readyModel(): AppModel? = withTimeoutOrNull(10_000) {
        snapshotFlow { app.session.model to app.session.restoring }.first { (model, restoring) ->
            model?.libraryReady == true || (model == null && !restoring)
        }.first
    }

    private fun <T> result(block: suspend () -> T): ListenableFuture<T> {
        val future = SettableFuture.create<T>()
        val job = scope.launch {
            try { future.set(block()) }
            catch (e: CancellationException) { future.cancel(false); throw e }
            catch (e: Exception) { future.setException(e) }
        }
        future.addListener({ if (future.isCancelled) job.cancel() }, Runnable::run)
        return future
    }

    private inner class Browse : MediaLibrarySession.Callback {
        override fun onConnect(session: MediaSession, controller: MediaSession.ControllerInfo): MediaSession.ConnectionResult =
            if (onGetSession(controller) != null) super.onConnect(session, controller) else MediaSession.ConnectionResult.reject()

        override fun onGetLibraryRoot(session: MediaLibrarySession, browser: MediaSession.ControllerInfo,
            params: LibraryParams?) = Futures.immediateFuture(LibraryResult.ofItem(folder(ROOT, "AIOBooks"), params))

        override fun onGetChildren(session: MediaLibrarySession, browser: MediaSession.ControllerInfo,
            parentId: String, page: Int, pageSize: Int, params: LibraryParams?): ListenableFuture<LibraryResult<ImmutableList<MediaItem>>> =
            result {
                val children = when (parentId) {
                    ROOT -> listOf(folder(CONTINUE, "Continue listening"), folder(LIBRARY, "Library"))
                    CONTINUE -> readyModel()?.continuingAudio().orEmpty().map(::book)
                    LIBRARY -> readyModel()?.playableAudio().orEmpty().sortedBy { it.title.lowercase() }.map(::book)
                    else -> return@result LibraryResult.ofError(LibraryResult.RESULT_ERROR_BAD_VALUE)
                }
                val start = (page.toLong() * pageSize).coerceIn(0L, children.size.toLong()).toInt()
                val end = (start.toLong() + pageSize).coerceIn(start.toLong(), children.size.toLong()).toInt()
                LibraryResult.ofItemList(children.subList(start, end), params)
            }

        override fun onGetItem(session: MediaLibrarySession, browser: MediaSession.ControllerInfo, mediaId: String) =
            result {
                val item = when (mediaId) {
                    ROOT -> folder(ROOT, "AIOBooks")
                    CONTINUE -> folder(CONTINUE, "Continue listening")
                    LIBRARY -> folder(LIBRARY, "Library")
                    else -> readyModel()?.playableAudio()?.find { mediaId == bookId(it) }?.let(::book)
                }
                if (item != null) LibraryResult.ofItem(item, null) else LibraryResult.ofError(LibraryResult.RESULT_ERROR_BAD_VALUE)
            }

        override fun onSetMediaItems(session: MediaSession, controller: MediaSession.ControllerInfo, mediaItems: List<MediaItem>,
            startIndex: Int, startPositionMs: Long): ListenableFuture<MediaSession.MediaItemsWithStartPosition> = result {
                val model = readyModel() ?: throw IllegalStateException("Sign in to AIOBooks on your phone.")
                val mediaId = mediaItems.singleOrNull()?.mediaId
                val item = model.playableAudio().find { mediaId == bookId(it) }
                    ?: throw IllegalArgumentException("Audiobook is unavailable.")
                bind(model)
                model.playback.selectFromCar(item)
            }

        override fun onAddMediaItems(session: MediaSession, controller: MediaSession.ControllerInfo,
            mediaItems: List<MediaItem>): ListenableFuture<List<MediaItem>> =
            Futures.immediateFailedFuture(UnsupportedOperationException("Select an audiobook from the library."))


    }

    private fun folder(id: String, title: String): MediaItem = MediaItem.Builder().setMediaId(id)
        .setMediaMetadata(MediaMetadata.Builder().setTitle(title).setIsBrowsable(true).setIsPlayable(false)
            .setMediaType(MediaMetadata.MEDIA_TYPE_FOLDER_AUDIO_BOOKS).build()).build()

    private fun bookId(item: LibraryItem) = "audio/${item.id}"

    private fun book(item: LibraryItem): MediaItem = MediaItem.Builder().setMediaId(bookId(item))
        .setMediaMetadata(MediaMetadata.Builder().setTitle(item.title).setArtist(item.author).setIsBrowsable(false)
            .setIsPlayable(true).setMediaType(MediaMetadata.MEDIA_TYPE_AUDIO_BOOK).build()).build()

    companion object {
        private var instance: PlaybackService? = null
        internal fun detach(engine: ExoPlayer) {
            val service = instance ?: return
            if (service.librarySession.player === engine) service.bind(null)
        }
    }
}
