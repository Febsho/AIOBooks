package me.febsho.aiobooks.feature.catalog

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.rememberScrollState
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.sp
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.*
import me.febsho.aiobooks.core.*
import me.febsho.aiobooks.design.*
import me.febsho.aiobooks.feature.settings.Field
import me.febsho.aiobooks.feature.club.ClubSheet
import me.febsho.aiobooks.feature.explore.ExploreLinks
import me.febsho.aiobooks.feature.explore.relatedShelves
import me.febsho.aiobooks.feature.explore.authorRoute
import me.febsho.aiobooks.feature.library.VersionsButton
import androidx.compose.runtime.saveable.rememberSaveable
import me.febsho.aiobooks.feature.library.SwitchFormatButton
import me.febsho.aiobooks.kit.*
import me.febsho.aiobooks.shell.*

internal val catalogKinds = listOf(BookKind.audio, BookKind.ebook, BookKind.comic, BookKind.manga)

/** Session-wide catalog cache and download job polling. */
class CatalogController {
    private val groups = mutableStateMapOf<BookKind, List<CatalogGroup>>()
    internal val recentDiscoveryPicks = mutableStateMapOf<BookKind, List<String>>()
    var jobs by mutableStateOf<List<me.febsho.aiobooks.kit.Job>>(emptyList())
        private set
    var opening by mutableStateOf("")
    var jobsLoaded by mutableStateOf(false)
        private set
    var jobError by mutableStateOf<String?>(null)
        private set
    var jobActions by mutableStateOf<Set<String>>(emptySet())
        private set
    // An empty value is a submission still waiting for its server job id.
    private val seenCommitted = mutableSetOf<String>()
    private val openWhenCommitted = mutableSetOf<String>()
    private var transfers by mutableStateOf<Map<String, String>>(emptyMap())
    fun cached(kind: BookKind) = groups[kind]

    fun job(release: Release) = transfers[release.id]?.takeIf { it.isNotEmpty() }?.let { id -> jobs.find { it.id == id } }
    fun transferBusy(release: Release) = release.id in transfers && (job(release)?.active ?: true)

    fun submit(release: Release, selection: ReleaseSelection, reviewId: String, fallback: Boolean, model: AppModel,
               finished: (Exception?) -> Unit) {
        if (transferBusy(release)) {
            finished(IllegalStateException("This release is already opening."))
            return
        }
        transfers = transfers + (release.id to "")
        selection.catalogID?.let { saveLastCatalogSource(model, it, release) }
        model.scope.launch {
            try {
                val response = model.client.startDownload(selection, reviewId, fallback, stream = true)
                check(response.ok) { "Invalid server response" }
                if (response.itemId.isNotEmpty()) {
                    transfers = transfers - release.id
                    model.refreshLibrary()
                    var item = model.library.find { it.id == response.itemId }
                    if (item == null) {
                        model.refreshLibrary()
                        item = model.library.find { it.id == response.itemId }
                    }
                    if (item != null) model.openStarted(item) else model.toast = model.libraryError ?: "Title not found in My Library."
                    finished(null)
                    return@launch
                }
                check(response.jobId.isNotEmpty()) { "Invalid server response" }
                transfers = transfers + (release.id to response.jobId)
                follow(response.jobId, model)
                finished(null)
            } catch (e: CancellationException) { throw e }
            catch (e: Exception) {
                transfers = transfers - release.id
                finished(e)
            }
        }
    }

    fun follow(jobId: String, model: AppModel) {
        openWhenCommitted.add(jobId)
        opening = "Preparing stream…"
        model.scope.launch {
            while (jobId in openWhenCommitted) {
                try { refreshJobs(model) }
                catch (e: CancellationException) { throw e }
                catch (e: Exception) { model.expired(e) }
                if (jobId in openWhenCommitted) delay(2000)
            }
        }
    }

    suspend fun act(action: JobAction, job: me.febsho.aiobooks.kit.Job, model: AppModel) {
        if (job.id in jobActions) return
        jobActions = jobActions + job.id
        try {
            model.client.job(job.id, action)
            refreshJobs(model)
        } catch (e: CancellationException) { throw e }
        catch (e: Exception) { model.report(e) }
        finally { jobActions = jobActions - job.id }
    }

    suspend fun load(model: AppModel, kind: BookKind): List<CatalogGroup> =
        model.client.catalog(kind, null).groups.also { groups[kind] = it }

    suspend fun artwork(path: String, title: String, model: AppModel, limit: Int = 600): ImageBitmap? =
        try { model.covers.image(path, limit) }
        catch (e: CancellationException) { throw e }
        catch (e: Exception) { model.expired(e); null }

    suspend fun refreshJobs(model: AppModel) {
        val before = jobs.filter { it.active }.map { it.id }.toSet()
        try { jobs = model.client.jobs().jobs }
        catch (e: CancellationException) { throw e }
        catch (e: Exception) { jobError = errorMessage(e); throw e }
        jobsLoaded = true
        jobError = null
        val completed = jobs.filter { it.committed == true && seenCommitted.add(it.id) }
        if (completed.any { it.id !in openWhenCommitted } || jobs.any { it.id in before && !it.active && it.id !in openWhenCommitted })
            model.refreshLibrary()
        for (job in jobs.filter { it.id in openWhenCommitted }) {
            if (job.committed == true && job.itemId.isNotBlank() && openWhenCommitted.remove(job.id)) {
                opening = ""
                model.refreshLibrary()
                var item = model.library.find { it.id == job.itemId }
                if (item == null) {
                    model.refreshLibrary()
                    item = model.library.find { it.id == job.itemId }
                }
                if (item != null) model.openStarted(item)
                else if (model.streamPick == null) model.toast = model.libraryError ?: "The title is ready. Open it from My Library."
            } else if (!job.active && job.committed != true) {
                openWhenCommitted.remove(job.id)
                model.toast = job.detail.ifBlank { "Could not prepare this title." }
            }
        }
    }

    suspend fun run(model: AppModel) {
        coroutineScope {
            launch {
                delay(1200)
                if (!model.offline) for (kind in catalogKinds) {
                    try { load(model, kind) } catch (e: CancellationException) { throw e } catch (e: Exception) { model.expired(e) }
                }
            }
            while (true) {
                if (!model.offline) try { refreshJobs(model) }
                catch (e: CancellationException) { throw e } catch (e: Exception) { model.expired(e) }
                delay(if (jobs.any { it.active }) 2000 else 15000)
            }
        }
    }
}

@Composable
internal fun AppModel.BookShelf(title: String, books: List<Book>, origin: String, horizontal: Int = 16) {
    BookRail(title, books.distinctBy { it.id }.map { catalogRow(it) }, origin, horizontal)

}

@Composable
fun DiscoveryView(model: AppModel, insets: PaddingValues) {
    val kind = model.discoveryCategory
    val index = catalogKinds.indexOf(kind).coerceAtLeast(0)
    var error by remember(kind) { mutableStateOf<String?>(null) }
    var attempt by remember { mutableIntStateOf(0) }
    val loaded = model.catalog.cached(kind)
    val groups = loaded?.map { group -> group.copy(items = group.items.filter(model.saved::visible)) }
        ?.filter { it.items.isNotEmpty() }
    val pool = randomPool(kind, groups.orEmpty())
    var picker by remember(kind) { mutableStateOf(false) }
    LaunchedEffect(model.randomRequested) {
        if (model.randomRequested) {
            picker = true
            model.randomRequested = false
        }
    }
    val recent = model.catalog.recentDiscoveryPicks
    LaunchedEffect(Unit) { model.saved.refreshNews() }
    LaunchedEffect(kind, attempt, model.offline) {
        model.category = kind
        error = null
        if (model.offline) {
            error = "Discovery is available online."
            return@LaunchedEffect
        }
        try {
            if (withTimeoutOrNull(30_000) { model.catalog.load(model, kind) } == null)
                error = "Discovery took too long to load."
        } catch (e: CancellationException) { throw e }
        catch (e: Exception) {
            model.expired(e)
            error = errorMessage(e)
        }
    }
    Page(insets, horizontal = 0, maxWidth = GalleryWidth) {
        item {
            Row(Modifier.padding(horizontal = 16.dp), verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Chips(catalogKinds.map { it.singular() }, index, { model.discoveryCategory = catalogKinds[it] }, Modifier.weight(1f))
                MenuPicker("", model.saved.language, discoveryLanguages, globe = true, select = model.saved::selectLanguage)
            }
        }
        if (!groups.isNullOrEmpty()) item("hero/${kind.rawValue}") {
            DiscoveryHero(model, groups)
        }
        val news = model.saved.news.filter(model.saved::visible)
        if (news.isNotEmpty()) item("author-news") { model.BookShelf("New from your authors", news, "discovery") }
        if (!groups.isNullOrEmpty()) item("picks/${kind.rawValue}") { DiscoveryPicks(model, kind, groups) }
        if (groups == null) item { error?.let { ErrorView(it) { attempt++ } } ?: ShelfLoading() }
        else {
            if (groups.isNotEmpty()) item("curated") { CuratedDecks(model, kind, groups) }
            items(groups, key = { it.title }) { group ->
                Box(Modifier.rise()) { model.BookShelf(group.title, group.items, "discovery") }
            }
            if (groups.isEmpty()) item {
                Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    EmptyView(if (loaded.isNullOrEmpty()) "The catalog is temporarily unavailable." else "No matching titles.",
                        Icons.Default.LibraryBooks)
                    if (loaded.isNullOrEmpty()) GlassButton({ attempt++ }) { Text("Retry") }
                    else GlassButton({ model.saved.selectLanguage(""); model.discoveryCategory = BookKind.audio }) { Text("Show audiobooks in all languages") }
                }
            }
            item("ranking-note") {
                Secondary("Monthly and yearly rankings reflect catalog trends recorded since setup.",
                    Modifier.padding(horizontal = 16.dp))
            }
        }
    }
    if (picker) BookSheet({ picker = false }) {
        when {
            loaded == null && error == null -> LoadingView()
            error != null -> ErrorView(error.orEmpty()) { attempt++ }
            else -> RandomReel(model, pool, recent[kind].orEmpty(), { recent[kind] = it }) {
                picker = false
                model.router.detail(it)
            }
        }
    }
}

@Composable
fun SearchView(model: AppModel, insets: PaddingValues) {
    var query by rememberSaveable { mutableStateOf(model.router.searchTitle.trim()) }
    var kindIndex by rememberSaveable { mutableIntStateOf(0) }
    var submitted by rememberSaveable { mutableStateOf(model.router.searchTitle.trim()) }
    var submission by remember { mutableIntStateOf(0) }
    var active by remember { mutableStateOf<String?>(null) }
    val results = remember { mutableStateMapOf<BookKind, Result<List<Book>>>() }
    val limits = rememberSaveable { mutableStateOf(arrayListOf(12, 12, 12, 12)) }
    var limitsFor by rememberSaveable { mutableStateOf("") }
    val storage = model.app.storage
    val recentKey = "aio.recentSearches"
    var recent by remember {
        mutableStateOf(runCatching {
            kitJson.decodeFromString<List<String>>(storage.getString(recentKey, null) ?: "[]")
        }.getOrDefault(emptyList()))
    }
    fun saveRecent(next: List<String>) {
        recent = next
        storage.edit().putString(recentKey, kitJson.encodeToString(next)).apply()
    }
    val focus = androidx.compose.ui.platform.LocalFocusManager.current
    val trimmed = query.trim()
    fun submit() {
        if (trimmed.length < 2) return
        focus.clearFocus()
        submitted = trimmed
        saveRecent((listOf(trimmed) + recent.filterNot { it.equals(trimmed, ignoreCase = true) }).take(8))
        submission++
    }
    val suggestionKind = catalogKinds.getOrElse(kindIndex - 1) { BookKind.audio }
    var suggestionsLoading by remember(suggestionKind) { mutableStateOf(false) }
    LaunchedEffect(trimmed.isEmpty(), suggestionKind, model.offline) {
        if (trimmed.isNotEmpty() || model.offline || model.catalog.cached(suggestionKind) != null) return@LaunchedEffect
        suggestionsLoading = true
        try { withTimeoutOrNull(30_000) { model.catalog.load(model, suggestionKind) } }
        catch (e: CancellationException) { throw e }
        catch (e: Exception) { model.expired(e) }
        finally { suggestionsLoading = false }
    }
    LaunchedEffect(trimmed, submission, model.offline) {
        val immediate = submitted == trimmed
        if (active != trimmed) { active = null; results.clear() }
        if (limitsFor != trimmed) {
            limits.value = ArrayList(List(catalogKinds.size) { 12 })
            limitsFor = trimmed
        }
        if (model.offline || trimmed.length < 2) return@LaunchedEffect
        if (!immediate) delay(if (trimmed.length == 2) 450L else 280L)
        active = trimmed
        catalogKinds.forEach { kind ->
            if (results[kind]?.isSuccess == true) return@forEach
            results.remove(kind)
            launch {
                results[kind] = try {
                    val result = withTimeoutOrNull(30_000) { model.client.catalog(kind, trimmed) }
                        ?: error("Search took too long to load.")
                    Result.success(result.groups.flatMap { it.items }.distinctBy { it.id })
                } catch (e: CancellationException) { throw e }
                catch (e: Exception) { model.expired(e); Result.failure(e) }
            }
        }
    }
    Page(insets) {
        item {
            SearchField(query, { query = it; if (submitted != it.trim()) submitted = "" }, "Title or author",
                onSearch = { submit() })
        }
        item {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Chips(listOf("All") + catalogKinds.map { it.label() }, kindIndex, { kindIndex = it }, Modifier.weight(1f))
                MenuPicker("", model.theme.language, catalogLanguages, globe = true) { model.theme.language = it }
            }
        }
        if (trimmed.isEmpty()) {
            if (recent.isNotEmpty()) item("recent-searches") {
                Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Heading("Recent searches", Modifier.weight(1f))
                        GlassButton({ saveRecent(emptyList()) }) { Text("Clear") }
                    }
                    recent.forEach { term ->
                        FormRow(term, icon = Icons.Default.History, onClick = {
                            query = term
                            submitted = term
                            submission++
                        })
                    }
                }
            }
            val kind = catalogKinds.getOrElse(kindIndex - 1) { BookKind.audio }
            val groups = model.catalog.cached(kind)
            val suggestions = randomPool(kind, groups.orEmpty()).filter(model.saved::visible)
            if (suggestions.isNotEmpty()) item("suggested") {
                model.BookShelf("Popular titles", suggestions, "search", horizontal = 0)
            } else if (suggestionsLoading) item("suggested-loading") { ShelfLoading() }
            else item("suggested-empty") {
                Column(horizontalAlignment = Alignment.CenterHorizontally, modifier = Modifier.fillMaxWidth()) {
                    EmptyView("No suggestions are available.", Icons.Default.Search)
                    GlassButton({ model.router.select(AppTab.discovery) }) { Text("Open Discovery") }
                }
            }
        }
        if (model.offline && trimmed.isNotEmpty()) item("offline-search") { Secondary("Catalog search is available online.") }
        if (!model.offline && active == trimmed) (if (kindIndex == 0) catalogKinds else listOf(catalogKinds[kindIndex - 1])).forEach { kind ->
            val result = results[kind]
            val books = result?.getOrNull()
            when {
                result == null -> item("search-busy-${kind.rawValue}") { LoadingView("Loading metadata …") }
                books == null -> item("search-error-${kind.rawValue}") {
                    ErrorView(errorMessage(result.exceptionOrNull() as Exception)) { submit() }
                }
                books.isEmpty() -> item("search-empty-${kind.rawValue}") { Secondary("No matches in this category.") }
                else -> {
                    item("search-head-${kind.rawValue}") {
                        ShelfHeading(kind.label(), { model.router.push(Route.Page(kind.label()) { padding ->
                            ShelfGrid(model, books.map { model.catalogRow(it) }, padding, "search/${kind.rawValue}")
                        }) })
                    }
                    val index = catalogKinds.indexOf(kind)
                    val limit = limits.value.getOrElse(index) { 12 }
                    items(books.take(limit), key = { "${kind.rawValue}/${it.id}" }) { book ->
                        val source = "search/${kind.rawValue}/${book.id}"
                        Row(Modifier.fillMaxWidth().clickable { model.router.detail(book, source) }.rise(),
                            horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                            model.Cover(book.cover, book.title, book.author, book.kind, Modifier.width(68.dp), source)
                            Column {
                                Text(book.title, style = Theme.bookCaption)
                                Secondary(book.author)
                                catalogText(book.year)?.let { Secondary(it) }
                            }
                        }
                    }
                    if (books.size > limit) item("search-more-${kind.rawValue}") {
                        GlassButton({ limits.value = ArrayList(limits.value).apply { set(index, limit + 24) } }) { Text("Show more") }
                    }
                }
            }
        }
    }
}

@Composable
fun DetailView(model: AppModel, start: Book, source: String?, insets: PaddingValues, startChapter: String = "") {
    var book by remember(start.id) { mutableStateOf(start) }
    var lookedUp by remember(start.id) { mutableStateOf(false) }
    var catalogReady by remember(start.id, source) { mutableStateOf(source?.startsWith("wishlist/") != true) }
    var expanded by remember { mutableStateOf(false) }
    val state = remember(start.id) { SourceState() }
    var origin by remember(start.id) { mutableStateOf("") }
    var format by remember(start.id) { mutableStateOf("") }
    var quality by remember(start.id) { mutableStateOf("") }
    var uncertain by remember(start.id) { mutableStateOf(false) }
    var chapter by remember(start.id, startChapter) { mutableStateOf(startChapter) }
    var reload by remember(start.id) { mutableIntStateOf(0) }
    var review by remember(start.id) { mutableStateOf<ReleaseRow?>(null) }
    var club by remember { mutableStateOf(false) }
    var sourcesOpen by remember(start.id) { mutableStateOf(false) }
    val listState = androidx.compose.foundation.lazy.rememberLazyListState()
    val scope = rememberCoroutineScope()
    val context = androidx.compose.ui.platform.LocalContext.current
    fun open(url: String) {
        try {
            context.startActivity(android.content.Intent(android.content.Intent.ACTION_VIEW, android.net.Uri.parse(url)))
        } catch (_: android.content.ActivityNotFoundException) {
            model.toast = "No browser is available."
        }
    }
    LaunchedEffect(start.id, source, model.offline) {
        model.category = start.kind
        model.lastOpenedCover = start.cover
        if (model.offline) {
            lookedUp = true
            return@LaunchedEffect
        }
        if (!catalogReady) {
            // Wishlist entries can come from an earlier server session. Search the catalog to
            // make the same book ID available to the source endpoints in this session.
            try {
                for (title in listOf(start.displayTitle, start.title).distinct()) {
                    if (withTimeoutOrNull(30_000) { model.client.catalog(start.kind, title) }
                        ?.groups.orEmpty().any { group -> group.items.any { it.id == start.id } })
                        break
                }
            } catch (e: CancellationException) { throw e }
            catch (e: Exception) { model.expired(e) }
            catalogReady = true
        }
        if (start.id.isNotBlank() && !start.id.startsWith("apple-")) {
            try { withTimeoutOrNull(30_000) { model.client.detail(start.id) }?.book?.let { book = it } }
            catch (e: CancellationException) { throw e } catch (e: Exception) { model.expired(e) }
        }
        lookedUp = true
    }
    LaunchedEffect(start.id, catalogReady, model.theme.language, chapter, reload, model.offline) {
        if (!catalogReady || model.offline) return@LaunchedEffect
        state.find(start, model.theme.language, chapter, model)
        if (state.rows.none { it.origin == origin }) origin = ""
        if (state.rows.none { it.format == format }) format = ""
        if (state.rows.none { it.quality == quality }) quality = ""
    }
    LaunchedEffect(start.id, catalogReady, model.theme.language, model.offline) {
        if (catalogReady && !model.offline && start.kind == BookKind.manga) state.browse(start, model.theme.language, model)
    }
    val owned = model.owned(book)
    val related = relatedShelves(model, book)
    Page(insets, maxWidth = DetailWidth, state = listState) {
        item("hero") {
            val shape = androidx.compose.foundation.shape.RoundedCornerShape(22.dp)
            val wide = LocalBookWindow.current.wide
            val facts: @Composable ColumnScope.() -> Unit = {
                book.metadata.keys.sorted().forEach { key ->
                    catalogText(book.metadata[key])?.let { value ->
                        Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                            Text(key, Modifier.width(100.dp), color = Theme.secondary, fontSize = 14.sp)
                            Text(value, Modifier.weight(1f), fontSize = 14.sp)
                        }
                    }
                }
            }
            DetailColumns(Modifier.clip(shape)
                .background(Brush.linearGradient(listOf(LocalAccent.current.copy(alpha = .3f), Color.White.copy(alpha = .035f))))
                .border(.5.dp, Color.White.copy(alpha = .14f), shape).padding(16.dp), spacing = 14.dp,
                cover = { modifier ->
                    val cover = owned?.cover?.ifBlank { book.cover } ?: book.cover
                    model.Cover(cover, book.title, book.author, book.kind, modifier.width(226.dp), source,
                        illuminate = true, pixelLimit = 1200, fallback = book.cover.takeIf { it != cover }.orEmpty())
                }, side = facts.takeIf { wide && book.metadata.isNotEmpty() }) {
                Secondary(book.kind.label() + (catalogText(book.year)?.let { " · $it" } ?: ""))
                Text(model.catalogTitle(book), style = Theme.bookHeading)
                if (!model.offline) {
                    GlassButton({ sourcesOpen = true }, prominent = true, enabled = catalogReady) {
                        Text(if (book.kind == BookKind.audio) "Listen" else "Read")
                    }
                }
                if (book.author.isNotBlank()) {
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        Text(book.author, Modifier.weight(1f).clickable {
                            model.router.push(authorRoute(model, book.author.substringBefore(",").trim(), book.kind))
                        }, color = LocalAccent.current)
                        if (model.saved.state != null) GlassButton({
                            model.saved.follow(book.author) {
                                (context as? MainActivity)?.requestAuthorNotifications()
                            }
                        }) { Text(if (model.saved.follows(book.author)) "Following" else "Follow") }
                    }
                } else if (!lookedUp) Secondary("Looking up author …")
                WishlistButton(model, start.copy(
                    author = start.author.ifBlank { book.author },
                    cover = start.cover.ifBlank { book.cover },
                    description = start.description.ifBlank { book.description },
                ))
                RatingView(book.rating?.average, book.rating?.count ?: 0, book.rating?.provider.orEmpty())
                Text(book.description.ifEmpty { if (lookedUp) "No description available." else "Loading description …" },
                    maxLines = if (expanded) Int.MAX_VALUE else 6,
                    overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis)
                if (book.description.length > 280) Text(if (expanded) "Show less" else "Show more",
                    Modifier.clickable { expanded = !expanded }, color = LocalAccent.current,
                    fontWeight = androidx.compose.ui.text.font.FontWeight.SemiBold)
                if (book.subjects.isNotEmpty()) Row(Modifier.horizontalScroll(rememberScrollState()),
                    horizontalArrangement = Arrangement.spacedBy(7.dp)) {
                    book.subjects.take(5).forEach {
                        Text(it, Modifier.clip(androidx.compose.foundation.shape.CircleShape)
                            .background(Color.White.copy(alpha = .08f)).padding(horizontal = 10.dp, vertical = 6.dp),
                            style = Theme.caption)
                    }
                }
                if (!wide) facts()
                book.metadataSource?.let { provider ->
                    val url = book.seriesUrl?.takeIf { it.startsWith("https://") }
                    if (url != null) Text("$provider ↗", Modifier.clickable { open(url) }, color = LocalAccent.current)
                    else Secondary(provider)
                }
                Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    GlassButton({ club = true }) { Text("Book club") }
                    owned?.let { VersionsButton(model, it) }
                }
                owned?.let { item ->
                    val action = model.finishAction(item)
                    GlassButton(action.perform) { Text(action.title) }
                    SwitchFormatButton(model, item)
                }
            }
        }
        if (!related.isEmpty) item("explore") { ExploreLinks(model, related) }
        if (model.offline) item("offline-sources") { Secondary("Sources are available online.") }
        else sourcePanel(model, book, state, origin, { origin = it }, format, { format = it }, quality, { quality = it }, uncertain,
            { uncertain = it }, chapter, { chapter = if (chapter == it) "" else it },
            rescan = { reload++ },
            more = { scope.launch { state.more(start, model.theme.language, chapter, model) } },
            review = { review = it })
    }
    if (club) ClubSheet(model, ClubTitle(book.title, book.author, book.kind), null) { club = false }
    if (sourcesOpen) BookSheet({ sourcesOpen = false }) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 8.dp),
            horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
            Heading("Sources")
            GlassButton({ sourcesOpen = false }) { Text("Close") }
        }
        androidx.compose.foundation.lazy.LazyColumn(Modifier.fillMaxWidth().fillMaxHeight(0.92f).padding(horizontal = 20.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)) {
            sourcePanel(model, book, state, origin, { origin = it }, format, { format = it }, quality, { quality = it }, uncertain,
                { uncertain = it }, chapter, { chapter = if (chapter == it) "" else it },
                rescan = { reload++ },
                more = { scope.launch { state.more(start, model.theme.language, chapter, model) } },
                review = { review = it }, heading = false)
        }
    }
    LaunchedEffect(model.router.media) { if (model.router.media != null) sourcesOpen = false }
    review?.let { row ->
        ReviewView(model, book, row, if (row.isChapter) row.release?.lang.orEmpty() else model.theme.language) {
            review = null
        }
    }
}

@Composable
fun ActivityView(model: AppModel, insets: PaddingValues) {
    val scope = rememberCoroutineScope()
    var deleting by remember { mutableStateOf<me.febsho.aiobooks.kit.Job?>(null) }
    suspend fun refresh() {
        try { model.catalog.refreshJobs(model) }
        catch (e: CancellationException) { throw e } catch (e: Exception) { model.expired(e) }
    }
    fun act(job: me.febsho.aiobooks.kit.Job, action: JobAction) =
        scope.launch { model.catalog.act(action, job, model) }
    LaunchedEffect(Unit) { refresh() }
    val jobs = model.catalog.jobs
    val active = jobs.count { it.active }
    Page(insets) {
        item {
            Secondary(if (jobs.isEmpty()) "Downloads and imports update automatically."
                else "$active active · ${jobs.size - active} finished")
        }
        if (jobs.isEmpty()) item {
            val error = model.catalog.jobError
            when {
                !model.catalog.jobsLoaded && error != null -> ErrorView(error) { scope.launch { refresh() } }
                !model.catalog.jobsLoaded -> LoadingView()
                else -> EmptyView("No imports yet.", Icons.Default.ArrowCircleDown)
            }
        }
        items(jobs, key = { it.id }) { job ->
            val failed = Regex("fail|error|cancel|interrupt", RegexOption.IGNORE_CASE).containsMatchIn(job.status)
            Column(Modifier.fillMaxWidth().clip(androidx.compose.foundation.shape.RoundedCornerShape(15.dp))
                .background(Color.White.copy(alpha = .055f)).padding(14.dp),
                verticalArrangement = Arrangement.spacedBy(11.dp)) {
                Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    Icon(if (job.active) Icons.Default.ArrowCircleDown else if (failed) Icons.Default.Error
                        else Icons.Default.CheckCircle, null,
                        tint = if (job.active) LocalAccent.current else if (failed) Color(0xffff9f0a) else Color(0xff30d158))
                    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(5.dp)) {
                        Text(job.title, fontWeight = androidx.compose.ui.text.font.FontWeight.SemiBold)
                        Secondary(listOf(job.status, job.detail, job.progress?.let { "${Math.round(it)}%" }.orEmpty())
                            .filter { it.isNotEmpty() }.joinToString(" · "))
                        if (job.active) JobProgress(job)
                    }
                }
                val enabled = job.id !in model.catalog.jobActions
                Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    if (job.committed == true) GlassButton({ scope.launch { model.openLibrary(job.title) } },
                        enabled = enabled) { Text("Open in Library") }
                    if (job.active) {
                        if (job.committed != true && job.cancel != true)
                            GlassButton({ act(job, JobAction.cancel) }, enabled = enabled) { Text("Cancel") }
                    } else {
                        GlassButton({ act(job, JobAction.dismiss) }, enabled = enabled) { Text("Dismiss") }
                        if (job.committed == true) GlassButton({ deleting = job }, enabled = enabled,
                            tint = Theme.destructive) { Text("Delete files", color = Theme.destructive) }
                    }
                }
            }
        }
    }
    deleting?.let { job ->
        ConfirmationDialog("Delete files?", "“${job.title}” is removed from the server. This cannot be undone.",
            listOf(BookAction("Delete", destructive = true) { act(job, JobAction.delete) })) { deleting = null }
    }
}

/**
 * The library servers sit next to the AIOBooks server (aiobooks.host, bookorbit.host, bookshelf.host),
 * so their addresses follow from the one the user signed in to.
 */
