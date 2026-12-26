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

internal const val ACTION_CONTINUE = "me.febsho.aiobooks.CONTINUE"
internal const val ACTION_RANDOM = "me.febsho.aiobooks.RANDOM"

enum class AppTab(val title: String) {
    overview("Overview"), library("My Library"), discovery("Discovery"), statistics("Statistics"), search("Search")
}

sealed class Route(val title: String, val source: String? = null) {
    data object history : Route("History")
    data object activity : Route("Activity")
    data object settings : Route("Settings")
    class settingsTopic(val topic: me.febsho.aiobooks.feature.settings.SettingsTopic) : Route(topic.title)
    data object sync : Route("Sync")
    data object trackers : Route("Tracking")
    data object backup : Route("Backup and history")
    data object profiles : Route("Account")
    data object serverUsers : Route("Server users")
    data object admin : Route("Admin")
    class editor(val itemID: String) : Route("Edit metadata")
    class mangaSeries(val folder: MangaSeries) : Route(folder.title)
    class libraryDetail(val itemID: String, val fallback: LibraryItem) : Route("")
    class detail(val book: Book, source: String? = null, val chapter: String = "") : Route(book.title, source)
    class Page(title: String, source: String? = null, val content: @Composable (PaddingValues) -> Unit) :
        Route(title, source)
}

class MediaPresentation(val item: LibraryItem, val source: String? = null, val bookmark: Bookmark? = null)
class Entry(val tab: AppTab, val route: Route? = null, val reader: MediaPresentation? = null,
            val depth: Int = 0) {
    val key = UUID.randomUUID().toString()
}

class Router(initial: AppTab) {
    var tab by mutableStateOf(initial)
        private set
    private var pages by mutableStateOf(AppTab.entries.associateWith { Entry(it) })
    private data class Visit(
        val tab: AppTab, val pages: Map<AppTab, Entry>,
        val libraryKind: BookKind?, val libraryVisit: Int, val searchTitle: String, val searchVisit: Int,
    )
    private val history = mutableStateListOf<Visit>().apply {
        if (initial != AppTab.overview) add(Visit(AppTab.overview, pages, null, 0, "", 0))
    }
    val top get() = pages.getValue(tab)
    val canGoBack get() = history.isNotEmpty()
    internal val retainedKeys get() = (pages.values + history.flatMap { it.pages.values }).map { it.key }.toSet()
    var libraryKind by mutableStateOf<BookKind?>(null)
        private set
    var libraryVisit by mutableIntStateOf(0)
        private set
    var searchTitle by mutableStateOf("")
        private set
    var searchVisit by mutableIntStateOf(0)
        private set
    var media by mutableStateOf<MediaPresentation?>(null)

    private fun rememberPage() {
        // Switching between tabs for hours must not keep every page ever seen.
        if (history.size >= 60) history.removeAt(0)
        history.add(Visit(tab, pages, libraryKind, libraryVisit, searchTitle, searchVisit))
    }

    fun push(route: Route) {
        rememberPage()
        pages = pages + (tab to Entry(tab, route, depth = top.depth + 1))
    }

    fun pop() {
        if (media != null) {
            media = null
            return
        }
        val previous = history.removeLastOrNull() ?: return
        pages = previous.pages
        tab = previous.tab
        libraryKind = previous.libraryKind
        libraryVisit = previous.libraryVisit
        searchTitle = previous.searchTitle
        searchVisit = previous.searchVisit
    }

    fun detail(book: Book, source: String? = null, chapter: String = "") = push(Route.detail(book, source, chapter))

    fun select(next: AppTab) {
        if (tab == next) {
            showRoot(next)
        } else {
            rememberPage()
            tab = next
        }
    }

    fun showRoot(next: AppTab) {
        if (tab == next && top.route == null) return
        rememberPage()
        if (pages.getValue(next).route != null) pages = pages + (next to Entry(next))
        tab = next
    }

    fun showLibrary(kind: BookKind? = null) {
        rememberPage()
        libraryKind = kind
        libraryVisit++
        pages = pages + (AppTab.library to Entry(AppTab.library))
        tab = AppTab.library
    }

    fun search(title: String) {
        rememberPage()
        searchTitle = title
        searchVisit++
        pages = pages + (AppTab.search to Entry(AppTab.search))
        tab = AppTab.search
    }
}

class AppModel internal constructor(
    val session: Session, profile: Profile, val endpoint: Endpoint, val client: AIOBooksClient, tab: AppTab
) {
    val app = session.app
    val theme = session.theme
    var profile by mutableStateOf(profile)
        internal set
    val username get() = profile.username
    val accountID = profile.accountID
    val directory = File(app.noBackupFilesDir, accountID).apply { mkdirs() }
    val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    val router = Router(tab)
    val downloads = app.library(accountID)
    private val seriesKey = "library.series.$accountID"
    private var seriesSummaries by mutableStateOf(runCatching {
        kitJson.decodeFromString<List<MangaSeries>>(app.storage.getString(seriesKey, null) ?: "[]")
    }.getOrDefault(emptyList()))
    val covers = CoverCache(File(directory, "offline/covers"), downloads.items, client, endpoint,
        seriesSummaries.map { it.cover })
    internal val chapterCovers = ChapterCovers(this)
    val progress = ProgressSync(client, profile.key, FileProgressStore(File(directory, "progress.json")))
    val playback = PlaybackController()
    val catalog = CatalogController()
    val tracking = TrackingController()
    val saved = SavedController(this)
    val preferences = SharedPreferences(this)
    internal val widget = ContinueWriter(app)
    internal val transfers = mutableMapOf<String, Job>()
    val fractions = mutableStateMapOf<String, Double>()
    val downloadErrors = mutableStateMapOf<String, String>()
    var pausedDownloads by mutableStateOf(app.storage.getStringSet("pausedDownloads.$accountID", emptySet()).orEmpty().toSet())
        private set
    var removeFinishedDownloads by mutableStateOf(app.storage.getBoolean("removeFinished.$accountID", false))
        private set

    internal fun downloadPaused(id: String, paused: Boolean) {
        pausedDownloads = if (paused) pausedDownloads + id else pausedDownloads - id
        app.storage.edit().putStringSet("pausedDownloads.$accountID", pausedDownloads).apply()
    }

    fun setRemoveFinished(value: Boolean) {
        removeFinishedDownloads = value
        app.storage.edit().putBoolean("removeFinished.$accountID", value).apply()
    }
    var titles by mutableStateOf(downloads.titles)
        internal set
    var positions by mutableStateOf(progress.snapshot.positions)
        private set
    var library by mutableStateOf(downloads.items)
    val mangaFolders by derivedStateOf { mangaFolders(library, seriesSummaries) }
    val works by derivedStateOf {
        LibraryWorks(library, positions, preferences.value<Map<String, String>>("versions").orEmpty(), ::finishKey)
    }
    val workLibrary by derivedStateOf { works.collapse(library) }
    var overviewCover by mutableStateOf<String?>(null)
    private val avatarKey = "avatar.$accountID"
    /** The own profile picture, also kept for offline starts. */
    var avatar by mutableStateOf(decodeAvatar(app.storage.getString(avatarKey, null).orEmpty()))
        private set

    internal fun showAvatar(encoded: String) {
        app.storage.edit().putString(avatarKey, encoded).apply()
        avatar = decodeAvatar(encoded)
    }
    var lastOpenedCover by mutableStateOf<String?>(null)

    fun workStatus(item: LibraryItem): WorkStatus = workStatus(positions[item.id], saved.isSetAside(item))

    /** Manga chapters stand as their series, once, wherever single titles are listed. */
    fun grouped(items: List<LibraryItem>): List<LibraryItem> {
        val folders = mangaFolders.flatMap { folder -> folder.chapters.map { it to folder } }.toMap()
        return items.map { item ->
            val folder = folders[item.id] ?: return@map item
            LibraryItem(id = folder.id, title = folder.title, author = folder.author,
                kind = folder.kind.takeIf { it.isNotBlank() }?.let(::BookKind) ?: item.kind,
                added = item.added, cover = folder.cover)
        }.distinctBy { it.id }
    }

    fun collectionBooks(collection: UserCollection, now: Long = System.currentTimeMillis()): List<LibraryItem> {
        val byID = library.associateBy { it.id }
        val matches = library.filter { item ->
            collection.rule?.matches(item, positions[item.id], workStatus(item), works.versions(item).size, now) == true
        }
        val members = (collection.items.mapNotNull(byID::get) + matches).distinctBy(works::key)
        if (!offline) return grouped(members.map(works::preferred))
        return grouped(works.collapse(members.flatMap(works::versions).filter { local(it.id) != null }))
    }

    /** Another version takes the place of a deleted one in the collections the title was added to by hand. */
    fun replaceInCollections(deleted: LibraryItem) {
        val next = works.versions(deleted).firstOrNull { it.id != deleted.id } ?: return
        preferences.collections.forEach { (key, collection) ->
            if (deleted.id in collection.items) preferences.updateCollection(key,
                collection.copy(items = collection.items.map { if (it == deleted.id) next.id else it }.distinct()))
        }
    }

    fun selectVersion(item: LibraryItem) {
        val selected = preferences.value<Map<String, String>>("versions").orEmpty()
        preferences.put("versions", selected + (works.key(item) to item.id))
    }

    var loadingLibrary by mutableStateOf(false)
    var libraryError by mutableStateOf<String?>(null)
    var offline by mutableStateOf(false)
    var needsSignIn by mutableStateOf(false)
    var active by mutableStateOf(true)
        private set
    var category by mutableStateOf(BookKind.audio)
    var discoveryCategory by mutableStateOf(
        listOf(BookKind.audio, BookKind.ebook, BookKind.comic, BookKind.manga)
            .firstOrNull { it.rawValue == theme.prefs.discoveryKind } ?: BookKind.audio
    )
    var randomRequested by mutableStateOf(false)
    var editingOverview by mutableStateOf(false)
    private var continueRequested = false
    private var receivedPositions = false
    var toast by mutableStateOf<String?>(null)
    var failure by mutableStateOf<String?>(null)
    private var revision = 0
    var libraryReady by mutableStateOf(false)
        private set
    private var requestedTitle: String? = null
    private var goalValue by mutableIntStateOf(app.storage.getInt("aio.goal.$accountID", 30))
    var goal: Int
        get() = preferences.value<DailyGoal>("goal")?.minutes ?: goalValue
        set(value) {
            preferences.put("goal", DailyGoal(value))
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

    val account = AccountSync(this)
    /** This device and the other devices of the profile together. */
    val activity: ActivityHistory get() = history.adding(account.others)

    fun activityReport(range: ActivityHistory.Range, kinds: Set<BookKind> = emptySet()) = activity.only(kinds).report(
        range, workLibrary.filter { kinds.isEmpty() || it.kind in kinds }, positions,
        representativeIDs = library.associate { it.id to works.preferred(it).id },
        knownAuthors = account.statTitles.mapValues { it.value.author },
    )

    fun signOut() {
        if (!active) return
        router.media = null
        playback.stop()
        playback.dispose()
        playback.reading = null
        active = false
        cancelDownloads()
        covers.cancelPending()
        session.finish(this)
    }
    fun expired(error: Throwable): Boolean {
        if (error !is ClientError.unauthorized) return false
        offline = true
        needsSignIn = true
        return true
    }
    fun report(error: Throwable) {
        if (active && error !is CancellationException && !expired(error)) failure = errorMessage(error)
    }

    suspend fun refreshLibrary() {
        if (!active || needsSignIn || !session.connected) return
        val request = ++revision
        loadingLibrary = true
        scope.launch {
            try { showAvatar(client.avatar().image) }
            catch (e: CancellationException) { throw e }
            catch (_: Exception) {} // An older server has no pictures.
        }
        libraryError = null
        try {
            val response = withTimeoutOrNull(60_000) { client.library() }
                ?: throw java.net.SocketTimeoutException("The library took too long to load.")
            val items = response.items.distinctBy { it.id }
            currentCoroutineContext().ensureActive()
            if (!active || request != revision) return
            library = items
            seriesSummaries = response.series
            app.storage.edit().putString(seriesKey, kitJson.encodeToString(response.series)).apply()
            val wasOffline = offline
            offline = false
            if (wasOffline) scope.launch {
                preferences.sync()
                saved.start()
            }
            updateDownloads(items)
            if (!active || request != revision) return
            resumeDownloads()
            covers.update(items, mangaFolders.map { it.cover })
            scope.launch {
                try { chapterCovers.sync(items) }
                catch (e: CancellationException) { throw e }
                catch (e: Exception) { report(e) }
            }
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
                libraryReady = true
                if (libraryError == null && !offline) widget.update(this)
                openRequestedTitle()
                openContinue()
            }
        }
    }

    fun refreshPositions() {
        positions = progress.snapshot.positions
        if (active && libraryReady) widget.update(this)
    }

    suspend fun pullPositions() {
        try { syncPositions() }
        catch (e: Exception) { currentCoroutineContext().ensureActive(); expired(e) }
        finally {
            receivedPositions = true
            openContinue()
        }
        if (active) saved.retryStart()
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
                openContinue()
                return
            } catch (e: ProgressError.syncInProgress) {
                if (attempt == 3) throw e
                delay(500)
            }
        }
    }

    internal fun startOffline() {
        libraryReady = true
        resumeDownloads()
        openContinue()
    }

    fun playableAudio() = works.collapse(library.filter {
        it.kind == BookKind.audio && it.files.isNotEmpty() && (!offline || local(it.id) != null)
    })

    fun continuingAudio() = playableAudio().filter { item ->
        positions[item.id]?.let { it.reset != true && it.done < .98 } == true
    }.sortedByDescending { positions[it.id]?.at ?: 0L }

    fun requestShortcut(action: String) {
        router.media = null
        when (action) {
            ACTION_CONTINUE -> {
                continueRequested = true
                openContinue()
            }
            ACTION_RANDOM, ACTION_AUTHOR_NEWS -> {
                router.showRoot(AppTab.discovery)
                randomRequested = action == ACTION_RANDOM
            }
        }
    }

    private fun openContinue() {
        if (!continueRequested || !libraryReady || !active) return
        val item = playback.current?.takeIf { (positions[it.id]?.done ?: 0.0) < .98 }
            ?: continuingAudio().firstOrNull()
        if (item != null) {
            continueRequested = false
            open(item)
        } else if (offline || receivedPositions || libraryError != null) {
            continueRequested = false
            toast = "No audiobook to continue."
        }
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
        } else if (libraryReady) {
            requestedTitle = null
            toast = libraryError ?: if (offline) "This title isn’t downloaded." else "Title not found in My Library."
        }
    }

    fun openBookmark(item: LibraryItem, mark: Bookmark) = open(item, bookmark = mark)

    var streamPick by mutableStateOf<LibraryItem?>(null)
    var streamBookmark by mutableStateOf<Bookmark?>(null)
    var streamSource by mutableStateOf<String?>(null)
    var host by mutableStateOf(false)

    fun requestPlay(item: LibraryItem, source: String? = null, bookmark: Bookmark? = null, chooseSource: Boolean = true) {
        mangaFolders.firstOrNull { it.id == item.id }?.let { router.push(Route.mangaSeries(it)); return }
        if (chooseSource && !offline && local(item.id) == null) {
            streamPick = item
            streamBookmark = bookmark
            streamSource = source
            return
        }
        open(item, source, bookmark)
    }

    fun openStarted(item: LibraryItem) {
        if (streamPick != null) open(item, streamSource, streamBookmark) else open(item)
    }

    fun open(item: LibraryItem, source: String? = null, bookmark: Bookmark? = null) {
        if (!active || router.media != null) return
        mangaFolders.firstOrNull { it.id == item.id }?.let { router.push(Route.mangaSeries(it)); return }
        if (offline && local(item.id) == null) {
            toast = "This title isn’t saved offline. Connect to stream it."
            return
        }
        category = item.kind
        lastOpenedCover = item.cover
        if (item.kind == BookKind.audio) {
            playback.start(item)
            bookmark?.takeIf { it.file in item.files.indices }?.let { playback.seek(PlaybackLocation(it.file, it.page.toDouble())) }
        }
        else {
            playback.pause()
            playback.preferReading()
        }
        router.media = MediaPresentation(item, source, bookmark)
    }

    suspend fun openLibrary(folder: String) {
        router.showLibrary()
        refreshLibrary()
        if (!active || router.tab != AppTab.library || router.top.route != null) return
        val item = library.find { it.folder == folder }
        if (item == null) toast = libraryError ?: "Title not found in My Library." else open(item)
    }
}
