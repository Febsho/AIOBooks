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
    var jobsLoaded by mutableStateOf(false)
        private set
    var jobError by mutableStateOf<String?>(null)
        private set
    var jobActions by mutableStateOf<Set<String>>(emptySet())
        private set
    // An empty value is a submission still waiting for its server job id.
    private var transfers by mutableStateOf<Map<String, String>>(emptyMap())
    fun cached(kind: BookKind) = groups[kind]

    fun job(release: Release) = transfers[release.id]?.takeIf { it.isNotEmpty() }?.let { id -> jobs.find { it.id == id } }
    fun transferBusy(release: Release) = release.id in transfers && (job(release)?.active ?: true)

    fun submit(release: Release, selection: ReleaseSelection, reviewId: String, fallback: Boolean, model: AppModel) {
        if (transferBusy(release) || job(release)?.committed == true) return
        transfers = transfers + (release.id to "")
        model.scope.launch {
            try {
                val response = model.client.startDownload(selection, reviewId, fallback)
                check(response.ok && response.jobId.isNotEmpty()) { "Invalid server response" }
                transfers = transfers + (release.id to response.jobId)
                refreshJobs(model)
            } catch (e: CancellationException) { throw e }
            catch (e: Exception) {
                transfers = transfers - release.id
                model.report(e)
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
        if (jobs.any { it.id in before && !it.active }) model.refreshLibrary()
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
    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Heading(title, Modifier.padding(horizontal = horizontal.dp))
        LazyRow(contentPadding = PaddingValues(horizontal = horizontal.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            items(books.distinctBy { it.id }, key = { it.id }) { book ->
                val source = "$origin/$title/${book.id}"
                Tile(catalogTitle(book), book.author, book.cover, book.kind, source, Modifier.width(if (origin == "wishlist") 116.dp else 132.dp),
                    badge = if (origin != "wishlist" && owned(book) != null) "In your library" else null) {
                    router.detail(book, source)
                }
            }
        }
    }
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
    LaunchedEffect(kind, attempt) {
        model.category = kind
        error = null
        try { model.catalog.load(model, kind) }
        catch (e: CancellationException) { throw e }
        catch (e: Exception) { if (!model.expired(e)) error = errorMessage(e) }
    }
    val context = androidx.compose.ui.platform.LocalContext.current
    val links = remember(context) {
        listOfNotNull(siblingUrl(context, "bookorbit", "/library/1")?.let { "BookOrbit ↗" to it },
            siblingUrl(context, "bookshelf")?.let { "Audiobookshelf ↗" to it })
    }
    Page(insets, horizontal = 0) {
        item {
            Row(Modifier.padding(horizontal = 16.dp), verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Chips(catalogKinds.map { it.singular() }, index, { model.discoveryCategory = catalogKinds[it] }, Modifier.weight(1f))
                MenuPicker("", model.saved.language, discoveryLanguages, globe = true, select = model.saved::selectLanguage)
                if (pool.isNotEmpty()) GlassIconButton(Icons.Default.Casino, "Random", { picker = true }, prominent = true)
            }
        }
        if (!groups.isNullOrEmpty()) item("hero/${kind.rawValue}") {
            DiscoveryHero(model, groups)
        }
        if (links.isNotEmpty()) item("introduction") {
            run {
                Row(Modifier.padding(horizontal = 16.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    links.forEach { (title, url) ->
                        Text(title, Modifier.clickable {
                            try {
                                context.startActivity(android.content.Intent(android.content.Intent.ACTION_VIEW,
                                    android.net.Uri.parse(url)))
                            } catch (_: android.content.ActivityNotFoundException) {
                                model.toast = "No browser is available."
                            }
                        }, color = LocalAccent.current, fontWeight = androidx.compose.ui.text.font.FontWeight.SemiBold)
                    }
                }
            }
        }
        val news = model.saved.news.filter(model.saved::visible)
        if (news.isNotEmpty()) item("author-news") { model.BookShelf("New from your authors", news, "discovery") }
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
    var query by remember(model.router.searchVisit) { mutableStateOf(model.router.searchTitle.trim()) }
    var kindIndex by remember(model.router.searchVisit) { mutableIntStateOf(0) }
    var submitted by remember(model.router.searchVisit) { mutableStateOf(model.router.searchTitle.trim()) }
    var submission by remember { mutableIntStateOf(0) }
    var active by remember { mutableStateOf<String?>(null) }
    val results = remember { mutableStateMapOf<BookKind, Result<List<Book>>>() }
    val limits = remember { mutableStateMapOf<BookKind, Int>() }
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
    LaunchedEffect(trimmed, submission) {
        val immediate = submitted == trimmed
        if (active != trimmed) { active = null; results.clear(); limits.clear() }
        if (trimmed.length < if (immediate) 2 else 3) return@LaunchedEffect
        if (!immediate) delay(750)
        active = trimmed
        catalogKinds.forEach { kind ->
            if (results[kind]?.isSuccess == true) return@forEach
            results.remove(kind)
            launch {
                results[kind] = try {
                    Result.success(model.client.catalog(kind, trimmed).groups.firstOrNull()?.items.orEmpty()
                        .distinctBy { it.id })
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
            val suggestions = randomPool(kind, groups.orEmpty()).filter(model.saved::visible).take(8)
            if (suggestions.isNotEmpty()) item("suggested") {
                model.BookShelf("Popular titles", suggestions, "search", horizontal = 0)
            } else if (groups == null && !model.offline) item("suggested-loading") { ShelfLoading() }
            else item("suggested-empty") {
                Column(horizontalAlignment = Alignment.CenterHorizontally, modifier = Modifier.fillMaxWidth()) {
                    EmptyView("No suggestions are available.", Icons.Default.Search)
                    GlassButton({ model.router.select(AppTab.discovery) }) { Text("Open Discovery") }
                }
            }
        }
        if (active == trimmed) (if (kindIndex == 0) catalogKinds else listOf(catalogKinds[kindIndex - 1])).forEach { kind ->
            item("search-head-${kind.rawValue}") { Heading(kind.label()) }
            val result = results[kind]
            val books = result?.getOrNull()
            when {
                result == null -> item("search-busy-${kind.rawValue}") { LoadingView("Loading metadata …") }
                books == null -> item("search-error-${kind.rawValue}") {
                    ErrorView(errorMessage(result.exceptionOrNull() as Exception)) { submit() }
                }
                books.isEmpty() -> item("search-empty-${kind.rawValue}") { Secondary("No matches in this category.") }
                else -> {
                    val limit = limits[kind] ?: 12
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
                        GlassButton({ limits[kind] = limit + 24 }) { Text("Show more") }
                    }
                }
            }
        }
    }
}

@Composable
fun DetailView(model: AppModel, start: Book, source: String?, insets: PaddingValues) {
    var book by remember(start.id) { mutableStateOf(start) }
    var lookedUp by remember(start.id) { mutableStateOf(false) }
    var catalogReady by remember(start.id, source) { mutableStateOf(source?.startsWith("wishlist/") != true) }
    var expanded by remember { mutableStateOf(false) }
    val state = remember(start.id) { SourceState() }
    var format by remember(start.id) { mutableStateOf("") }
    var quality by remember(start.id) { mutableStateOf("") }
    var uncertain by remember(start.id) { mutableStateOf(false) }
    var chapter by remember(start.id) { mutableStateOf("") }
    var reload by remember(start.id) { mutableIntStateOf(0) }
    var review by remember(start.id) { mutableStateOf<ReleaseRow?>(null) }
    var club by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    val context = androidx.compose.ui.platform.LocalContext.current
    fun open(url: String) {
        try {
            context.startActivity(android.content.Intent(android.content.Intent.ACTION_VIEW, android.net.Uri.parse(url)))
        } catch (_: android.content.ActivityNotFoundException) {
            model.toast = "No browser is available."
        }
    }
    LaunchedEffect(start.id, source) {
        model.category = start.kind
        if (!catalogReady) {
            // Wishlist entries can come from an earlier server session. Search the catalog to
            // make the same book ID available to the source endpoints in this session.
            try {
                for (title in listOf(start.displayTitle, start.title).distinct()) {
                    if (model.client.catalog(start.kind, title).groups.any { group -> group.items.any { it.id == start.id } })
                        break
                }
            } catch (e: CancellationException) { throw e }
            catch (e: Exception) { model.expired(e) }
            catalogReady = true
        }
        if (!start.id.startsWith("apple-") && (start.kind == BookKind.ebook || start.kind == BookKind.comic)) {
            try { model.client.detail(start.id).book?.let { book = it } }
            catch (e: CancellationException) { throw e } catch (e: Exception) { model.expired(e) }
        }
        lookedUp = true
    }
    LaunchedEffect(start.id, catalogReady, model.theme.language, chapter, reload) {
        if (!catalogReady) return@LaunchedEffect
        state.find(start, model.theme.language, chapter, model)
        if (state.rows.none { it.format == format }) format = ""
        if (state.rows.none { it.quality == quality }) quality = ""
    }
    LaunchedEffect(start.id, catalogReady, model.theme.language) {
        if (catalogReady && start.kind == BookKind.manga) state.browse(start, model.theme.language, model)
    }
    val owned = model.owned(book)
    Page(insets) {
        item("hero") {
            val shape = androidx.compose.foundation.shape.RoundedCornerShape(22.dp)
            Column(Modifier.fillMaxWidth().clip(shape)
                .background(Brush.linearGradient(listOf(LocalAccent.current.copy(alpha = .3f), Color.White.copy(alpha = .035f))))
                .border(.5.dp, Color.White.copy(alpha = .14f), shape).padding(16.dp),
                verticalArrangement = Arrangement.spacedBy(14.dp)) {
                model.Cover(book.cover, book.title, book.author, book.kind,
                    Modifier.width(226.dp).align(Alignment.CenterHorizontally).driftingCover(), source,
                    illuminate = true, pixelLimit = 1200)
                Secondary(book.kind.label() + (catalogText(book.year)?.let { " · $it" } ?: ""))
                Text(model.catalogTitle(book), style = Theme.bookHeading)
                if (book.author.isNotBlank()) {
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        Text(book.author, Modifier.weight(1f).clickable {
                            model.router.push(me.febsho.aiobooks.feature.explore.exploreRoute(model,
                                book.author.substringBefore(",").trim(), me.febsho.aiobooks.feature.explore.ExploreMode.Author))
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
                book.metadata.keys.sorted().forEach { key ->
                    catalogText(book.metadata[key])?.let { value ->
                        Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                            Text(key, Modifier.width(100.dp), color = Theme.secondary, fontSize = 14.sp)
                            Text(value, Modifier.weight(1f), fontSize = 14.sp)
                        }
                    }
                }
                book.metadataSource?.let { provider ->
                    val url = book.seriesUrl?.takeIf { it.startsWith("https://") }
                    if (url != null) Text("$provider ↗", Modifier.clickable { open(url) }, color = LocalAccent.current)
                    else Secondary(provider)
                }
                Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    if (owned != null) GlassButton({ model.open(owned) }, prominent = true) {
                        Text(if (book.kind == BookKind.audio) "Listen" else "Read")
                    }
                    GlassButton({ club = true }) { Text("Book club") }
                }
                owned?.let { SwitchFormatButton(model, it) }
            }
        }
        item("explore") { ExploreLinks(model, book) }
        sourcePanel(model, start, state, format, { format = it }, quality, { quality = it }, uncertain,
            { uncertain = it }, chapter, { chapter = if (chapter == it) "" else it },
            rescan = { reload++ },
            more = { scope.launch { state.more(start, model.theme.language, chapter, model) } },
            review = { review = it })
    }
    if (club) ClubSheet(model, ClubTitle(book.title, book.author, book.kind), null) { club = false }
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
internal fun siblingUrl(context: android.content.Context, name: String, path: String = ""): String? {
    val origin = context.getSharedPreferences("aiobooks", android.content.Context.MODE_PRIVATE)
        .getString("serverOrigin", null) ?: return null
    val host = android.net.Uri.parse(origin).host?.takeIf { it.startsWith("aiobooks.") } ?: return null
    return "https://$name${host.removePrefix("aiobooks")}$path"
}
