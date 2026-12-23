package me.febsho.aiobooks.core

import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.runtime.*
import java.io.File
import java.util.UUID
import kotlinx.coroutines.*
import kotlinx.coroutines.Job
import kotlinx.serialization.*
import me.febsho.aiobooks.feature.catalog.CatalogController
import me.febsho.aiobooks.feature.library.PlaybackController
import me.febsho.aiobooks.feature.settings.TrackingController
import me.febsho.aiobooks.kit.*

enum class AppTab(val title: String) {
    overview("Overview"), library("My Library"), discovery("Discovery"), statistics("Statistics"), search("Search")
}

sealed class Route(val title: String, val source: String? = null) {
    data object history : Route("History")
    data object activity : Route("Activity")
    data object settings : Route("Settings")
    data object connections : Route("Connections")
    data object sync : Route("Sync")
    data object trackers : Route("Tracking")
    data object backup : Route("Data on this device")
    data object profiles : Route("Profiles")
    class editor(val itemID: String) : Route("Edit metadata")
    class detail(val book: Book, source: String? = null) : Route(book.title, source)
    class Page(title: String, source: String? = null, val content: @Composable (PaddingValues) -> Unit) :
        Route(title, source)
}

class MediaPresentation(val item: LibraryItem, val source: String? = null)
class Entry(val tab: AppTab, val route: Route? = null, val reader: MediaPresentation? = null,
            val depth: Int = 0) {
    val key = UUID.randomUUID().toString()
}

class Router(initial: AppTab) {
    var tab by mutableStateOf(initial)
    private val stacks = mutableStateMapOf<AppTab, List<Entry>>().apply {
        AppTab.entries.forEach { put(it, listOf(Entry(it))) }
    }
    val top get() = stacks.getValue(tab).last()
    val paths get() = stacks.mapValues { (_, entries) -> entries.mapNotNull { it.route } }
    internal fun contains(entry: Entry) = stacks[entry.tab]?.contains(entry) == true
    var libraryKind by mutableStateOf<BookKind?>(null)
    var libraryVisit by mutableIntStateOf(0)
    var searchTitle by mutableStateOf("")
    var searchVisit by mutableIntStateOf(0)
    var media by mutableStateOf<MediaPresentation?>(null)

    fun push(route: Route) { stacks[tab] = stacks.getValue(tab) + Entry(tab, route, depth = top.depth + 1) }
    fun pop() {
        if (media != null) media = null
        else if (top.depth > 0) stacks[tab] = stacks.getValue(tab).dropLast(1)
    }
    fun detail(book: Book, source: String? = null) = push(Route.detail(book, source))
    fun select(next: AppTab) {
        if (tab == next) stacks[next] = stacks.getValue(next).take(1)
        tab = next
    }
    fun showLibrary(kind: BookKind? = null) {
        libraryKind = kind
        libraryVisit++
        stacks[AppTab.library] = listOf(Entry(AppTab.library))
        tab = AppTab.library
    }
    fun search(title: String) {
        searchTitle = title
        searchVisit++
        stacks[AppTab.search] = listOf(Entry(AppTab.search))
        tab = AppTab.search
    }
}

class AppModel internal constructor(
    val session: Session, val profile: Profile, val endpoint: Endpoint, val client: AIOBooksClient, tab: AppTab
) {
    val app = session.app
    val theme = session.theme
    val username = profile.username
    val accountID = profile.accountID
    val directory = File(app.noBackupFilesDir, accountID).apply { mkdirs() }
    val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    val router = Router(tab)
    val downloads = app.library(accountID)
    val covers = CoverCache(File(directory, "offline/covers"), downloads.items, client, endpoint)
    val progress = ProgressSync(client, username, FileProgressStore(File(directory, "progress.json")))
    val playback = PlaybackController()
    val catalog = CatalogController()
    val tracking = TrackingController()
    internal val widget = ContinueWriter(app)
    internal val transfers = mutableMapOf<String, Job>()
    val fractions = mutableStateMapOf<String, Double>()
    val downloadErrors = mutableStateMapOf<String, String>()
    var titles by mutableStateOf(downloads.titles)
        internal set
    var positions by mutableStateOf(progress.snapshot.positions)
        private set
    var library by mutableStateOf(downloads.items)
    var loadingLibrary by mutableStateOf(false)
    var libraryError by mutableStateOf<String?>(null)
    var offline by mutableStateOf(false)
    var active by mutableStateOf(true)
        private set
    var category by mutableStateOf(BookKind.audio)
    var toast by mutableStateOf<String?>(null)
    var failure by mutableStateOf<String?>(null)
    private var revision = 0
    private var ready = false
    private var requestedTitle: String? = null
    private var goalValue by mutableIntStateOf(app.storage.getInt("aio.goal.$accountID", 30))
    var goal: Int
        get() = goalValue
        set(value) {
            goalValue = value
            app.storage.edit().putInt("aio.goal.$accountID", value).apply()
        }
    internal var historySave: Job? = null
    private var records by mutableStateOf(kitJson.decodeFromString<ActivityHistory>(
        app.storage.getString("history.$accountID", null) ?: "{}"))
    var history: ActivityHistory
        get() = records
        set(value) {
            if (!active) return
            val copy = ActivityHistory(value.days)
            records = copy
            val previous = historySave
            historySave = app.io.launch {
                previous?.join()
                app.storage.edit().putString("history.$accountID", kitJson.encodeToString(copy)).apply()
            }
        }
    fun record(block: (ActivityHistory) -> Unit) { history = ActivityHistory(history.days).also(block) }

    fun signOut() = finish(logout = true)
    fun leave() = finish()
    private fun finish(logout: Boolean = false, expired: Boolean = false) {
        if (!active) return
        router.media = null
        playback.stop()
        playback.reading = null
        active = false
        cancelDownloads()
        covers.cancelPending()
        session.finish(this, logout, expired)
    }
    fun expired(error: Throwable): Boolean {
        if (error !is ClientError.unauthorized) return false
        finish(expired = true)
        return true
    }
    fun report(error: Throwable) {
        if (active && error !is CancellationException && !expired(error)) failure = errorMessage(error)
    }

    suspend fun refreshLibrary() {
        if (!active) return
        val request = ++revision
        loadingLibrary = true
        libraryError = null
        try {
            val items = client.library().items.distinctBy { it.id }
            currentCoroutineContext().ensureActive()
            if (!active || request != revision) return
            library = items
            offline = false
            updateDownloads(items)
            if (!active || request != revision) return
            resumeDownloads()
            scope.launch { covers.update(items) }
            scope.launch { pullPositions() }
            playback.reading?.let { book -> playback.reading = items.find { it.id == book.id } }
            playback.current?.let { audio ->
                if (items.none { it.id == audio.id }) {
                    playback.stop(save = false)
                    if (router.media?.item?.kind == BookKind.audio) router.media = null
                }
            }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            if (!expired(e) && request == revision) {
                if (e.isConnectivityFailure) offline = true else libraryError = errorMessage(e)
            }
        } finally {
            if (active && request == revision) {
                loadingLibrary = false
                ready = true
                if (libraryError == null && !offline) widget.update(this)
                openRequestedTitle()
            }
        }
    }

    fun refreshPositions() {
        positions = progress.snapshot.positions
        if (active && ready) widget.update(this)
    }

    suspend fun pullPositions() {
        try { syncPositions() } catch (e: Exception) { currentCoroutineContext().ensureActive(); expired(e) }
    }

    suspend fun syncPositions(itemID: String? = null, pull: Boolean = true) {
        if (!active || client.username == null) return
        repeat(4) { attempt ->
            currentCoroutineContext().ensureActive()
            try {
                if (pull) progress.synchronize(itemID) else progress.flush()
                val previous = positions
                refreshPositions()
                val id = playback.current?.id
                if (itemID == null && !playback.playing && id != null) {
                    positions[id]?.takeIf { it.at > (previous[id]?.at ?: 0L) }?.let(playback::adopt)
                }
                return
            } catch (e: ProgressError.syncInProgress) {
                if (attempt == 3) throw e
                delay(500)
            }
        }
    }

    internal fun startOffline() {
        ready = true
        resumeDownloads()
    }

    fun requestTitle(token: String) {
        requestedTitle = token
        openRequestedTitle()
    }

    fun openRequestedTitle() {
        val token = requestedTitle ?: return
        if (!active) return
        val item = library.find { ContinueWriter.token(accountID, it.id) == token }
        if (item != null) {
            val shown = router.media
            if (shown != null && shown.item.id != item.id) {
                router.media = null
                return
            }
            requestedTitle = null
            if (shown == null) open(item)
        } else if (ready) {
            requestedTitle = null
            toast = libraryError ?: if (offline) "This title isn’t downloaded." else "Title not found in My Library."
        }
    }

    fun open(item: LibraryItem, source: String? = null) {
        if (!active || router.media != null) return
        if (offline && local(item.id) == null) {
            toast = "This title isn’t downloaded. Connect to download it."
            return
        }
        category = item.kind
        if (item.kind == BookKind.audio) playback.start(item)
        else {
            playback.pause()
            playback.preferReading()
        }
        router.media = MediaPresentation(item, source)
    }

    suspend fun openLibrary(folder: String) {
        router.showLibrary()
        refreshLibrary()
        if (!active || router.tab != AppTab.library || router.top.route != null) return
        val item = library.find { it.folder == folder }
        if (item == null) toast = libraryError ?: "Title not found in My Library." else open(item)
    }
}
