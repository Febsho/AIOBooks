package me.febsho.aiobooks.core

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Context
import android.content.pm.ServiceInfo
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.work.*
import java.io.File
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.*
import me.febsho.aiobooks.design.BookAction
import me.febsho.aiobooks.feature.library.ReaderPaper
import me.febsho.aiobooks.kit.*

private fun workName(identity: String) = "offline.$identity"
private fun AIOBooksClient.credential() = hash(resourceRequest("/").header("Cookie").orEmpty())

class DownloadWorker(context: Context, params: WorkerParameters) : CoroutineWorker(context, params) {
    private val app = applicationContext as BooksApp

    private fun foreground(title: String, fraction: Double? = null): ForegroundInfo {
        val manager = app.getSystemService(NotificationManager::class.java)
        manager.createNotificationChannel(NotificationChannel("offline", "Offline downloads", NotificationManager.IMPORTANCE_LOW))
        val notification = Notification.Builder(app, "offline").setContentTitle(title)
            .setContentText(fraction?.let { "Offline download · ${(it * 100).toInt()} %" } ?: "Offline download")
            .setProgress(100, ((fraction ?: 0.0) * 100).toInt(), fraction == null).setSmallIcon(android.R.drawable.stat_sys_download)
            .setOngoing(true).setOnlyAlertOnce(true).build()
        return ForegroundInfo(id.hashCode(), notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
    }

    override suspend fun doWork(): Result = withContext(Dispatchers.IO) {
        try {
            val profile = Profile(requireNotNull(inputData.getString("server")), requireNotNull(inputData.getString("user")),
                inputData.getString("profileKey") ?: requireNotNull(inputData.getString("user")))
            val wifiOnly = ThemePreferences(app.storage).prefs.wifiOnly
            val connectivity = app.getSystemService(ConnectivityManager::class.java)
            val network = connectivity.getNetworkCapabilities(connectivity.activeNetwork)
            if (wifiOnly && network?.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) != true) {
                return@withContext Result.retry()
            }
            val endpoint = Endpoint(profile.server)
            val client = app.client(endpoint, profile.key)
            val library = app.library(profile.accountID)
            val title = synchronized(library) {
                library.titles.values.find { it.identity == inputData.getString("identity") }
            } ?: return@withContext Result.failure()
            if (title.complete) return@withContext Result.success()
            if (client.credential() != inputData.getString("credential")) throw ClientError.sessionChanged
            // A background restart may have no foreground service launch exemption.
            try { setForeground(foreground(title.item.title)) } catch (_: IllegalStateException) { ensureActive() }
            val covers = CoverCache(File(app.noBackupFilesDir, "${profile.accountID}/offline/covers"),
                listOf(title.item), client, endpoint)
            try { withTimeoutOrNull(8_000) { covers.persist(title.item.cover) } }
            catch (e: ClientError.unauthorized) { throw e }
            catch (e: CancellationException) { throw e }
            catch (_: Exception) { /* Artwork is optional for offline reading. */ }
            var last = 0
            val result = title.transfer(client) { fraction ->
                val step = (fraction * 1000).toInt()
                if (step > last) {
                    last = step
                    setProgress(workDataOf("fraction" to fraction))
                    app.getSystemService(NotificationManager::class.java)
                        .notify(id.hashCode(), foreground(title.item.title, fraction).notification)
                }
            }
            ensureActive()
            library.publish(result)
            Result.success()
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            Result.failure(workDataOf("error" to errorMessage(e).take(1000),
                "expired" to (e is ClientError.unauthorized), "credential" to inputData.getString("credential")))
        }
    }
}

fun AppModel.local(id: String) = titles[id]?.takeIf { it.complete }

internal fun AppModel.resumeDownloads() {
    for ((id, title) in titles) {
        if (!title.complete && id !in pausedDownloads && id !in downloadErrors && (!offline || !title.hasRenderedPages))
            download(title.item, title.options)
    }
}

private val AppModel.work get() = WorkManager.getInstance(app)

internal fun AppModel.cancelDownloads() {
    transfers.values.toList().forEach { it.cancel() }
    work.cancelAllWorkByTag(accountID)
}

private fun AppModel.cancelTransfer(id: String, title: OfflineTitle?) {
    transfers.remove(id)?.cancel()
    title?.let { work.cancelUniqueWork(workName(it.identity)) }
    fractions.remove(id)
    downloadErrors.remove(id)
}

internal suspend fun AppModel.updateDownloads(items: List<LibraryItem>) {
    val previous = titles
    try { withContext(Dispatchers.IO) { downloads.update(items) } }
    catch (e: CancellationException) { throw e } catch (e: Exception) { report(e) }
    titles = downloads.titles
    for ((id, title) in previous) if (titles[id]?.identity != title.identity) cancelTransfer(id, title)
}

fun AppModel.download(item: LibraryItem, options: ReaderOptions = ReaderOptions()) {
    val id = item.id
    if (!active || id in transfers || local(id) != null) return
    if (needsSignIn) { toast = "Sign in again to download titles."; return }
    downloadPaused(id, false)
    fractions[id] = 0.0
    downloadErrors.remove(id)
    val chosen = if (item.kind == BookKind.audio || options.width != null) options else {
        val config = app.resources.configuration
        val paper = preferences.value<ReaderPaper>("reader.${item.kind.rawValue}") ?: ReaderPaper.load(this, item.kind)
        val font = preferences.value<TitleSettings>("title.$id")?.font ?: paper.font
        val extension = item.files.firstOrNull()?.let { it.ext.ifBlank { it.name.substringAfterLast('.', "") } }.orEmpty()
        readerOptions(config.screenWidthDp.toDouble(), config.screenHeightDp.toDouble(), app.resources.displayMetrics.density.toDouble(),
            paper.layout != "Single", readerUsesTextLayout(extension), font, paper.size)
    }
    val transfer = scope.launch(start = CoroutineStart.LAZY) {
        try {
            val title = withContext(Dispatchers.IO) { downloads.prepare(item, chosen) }
            titles = downloads.titles
            if (!active || title.complete || titles[id]?.identity != title.identity) return@launch
            val name = workName(title.identity)
            val constraints = Constraints.Builder()
            if (theme.prefs.wifiOnly) {
                val wifi = NetworkRequest.Builder().addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
                    .addCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET).build()
                constraints.setRequiredNetworkRequest(wifi, NetworkType.CONNECTED)
            } else constraints.setRequiredNetworkType(NetworkType.CONNECTED)
            val request = OneTimeWorkRequestBuilder<DownloadWorker>().addTag(accountID)
                .setInputData(workDataOf("identity" to title.identity, "server" to profile.server,
                    "user" to username, "profileKey" to profile.key, "credential" to client.credential()))
                .setConstraints(constraints.build()).build()
            // KEEP reattaches to a job restored by WorkManager after process death.
            val operation = work.enqueueUniqueWork(name, ExistingWorkPolicy.KEEP, request)
            withContext(Dispatchers.IO) { operation.result.get() }
            val done = work.getWorkInfosForUniqueWorkFlow(name).mapNotNull { list ->
                list.firstOrNull { !it.state.isFinished } ?: list.find { it.id == request.id } ?: list.lastOrNull()
            }.first { info ->
                val value = info.progress.getDouble("fraction", 0.0)
                if (value > (fractions[id] ?: 0.0)) fractions[id] = value
                info.state.isFinished
            }
            titles = downloads.titles
            if (!active || titles[id]?.identity != title.identity) return@launch
            if (local(id) != null) {
                if (library.none { it.id == id }) library = library + title.item
                playback.useDownload(id)
                widget.update(this@download)
            }
            else if (done.state == WorkInfo.State.FAILED) {
                val data = done.outputData
                if (data.getBoolean("expired", false) && data.getString("credential") == client.credential())
                    expired(ClientError.unauthorized())
                else downloadErrors[id] = data.getString("error") ?: "Download failed."
            }
        } catch (e: Exception) {
            ensureActive()
            if (!expired(e)) downloadErrors[id] = errorMessage(e)
        } finally {
            if (transfers[id] === coroutineContext[kotlinx.coroutines.Job]) {
                transfers.remove(id)
                fractions.remove(id)
            }
        }
    }
    transfers[id] = transfer
    transfer.start()
}

fun AppModel.pauseDownload(id: String) {
    if (local(id) != null) return
    downloadPaused(id, true)
    cancelTransfer(id, titles[id])
}

fun AppModel.removeDownload(id: String, keepCurrent: Boolean = false) {
    downloadPaused(id, false)
    cancelTransfer(id, titles[id])
    scope.launch {
        try {
            withContext(Dispatchers.IO) { downloads.remove(id) }
            titles = downloads.titles
            val opened = router.media?.item
            if (!keepCurrent && offline && opened?.id == id && opened.kind != BookKind.audio) router.media = null
            if (playback.current?.id == id && playback.playing) playback.useDownload(id)
        } catch (e: CancellationException) { throw e }
        catch (e: Exception) { report(e) }
    }
}

fun AppModel.downloadActions(item: LibraryItem, options: ReaderOptions = ReaderOptions()): List<BookAction> = buildList {
    val id = item.id
    if (local(id) != null) add(BookAction("Remove offline copy", Icons.Default.RemoveCircleOutline) { removeDownload(id) })
    else {
        downloadErrors[id]?.let { add(BookAction(it, enabled = false) {}) }
        if (id !in fractions) add(BookAction(if (id in titles) "Resume offline copy" else "Save offline",
            Icons.Default.ArrowCircleDown) { download(item, options) })
        if (id in fractions) add(BookAction("Pause offline copy", Icons.Default.Pause) { pauseDownload(id) })
        if (id in fractions || id in titles) add(BookAction("Cancel offline copy", Icons.Default.Cancel) { removeDownload(id) })
    }
}
