package me.febsho.aiobooks.feature.catalog

import android.content.Intent
import android.net.Uri
import androidx.compose.animation.core.*
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.items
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
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import kotlinx.coroutines.*
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import me.febsho.aiobooks.core.*
import me.febsho.aiobooks.design.*
import me.febsho.aiobooks.kit.*
import me.febsho.aiobooks.feature.library.SearchPicker
import me.febsho.aiobooks.shell.*
import java.util.Locale

val catalogLanguages = listOf(
    "" to "All languages", "de" to "German", "en" to "English", "fr" to "French",
    "es" to "Spanish", "it" to "Italian", "pt" to "Portuguese", "nl" to "Dutch",
    "pl" to "Polish", "ru" to "Russian", "uk" to "Ukrainian", "ja" to "Japanese",
    "ko" to "Korean", "zh" to "Chinese", "ar" to "Arabic", "hi" to "Hindi",
    "sv" to "Swedish", "da" to "Danish", "no" to "Norwegian", "fi" to "Finnish", "tr" to "Turkish",
)

fun languageName(code: String?): String? =
    code?.takeIf { it.isNotEmpty() }?.let { wanted -> catalogLanguages.find { it.first == wanted }?.second }

fun catalogText(value: Any?): String? = when (value) {
    null -> null
    is JsonPrimitive -> value.contentOrNull?.takeIf { it.isNotEmpty() }
    else -> value.toString().trim('"').takeIf { it.isNotEmpty() && it != "null" }
}

/** A pill that opens a glass menu, like an iOS menu picker. */
@Composable
fun MenuPicker(title: String, value: String, options: List<Pair<String, String>>, globe: Boolean = false, select: (String) -> Unit) {
    var open by remember { mutableStateOf(false) }
    Column {
        if (title.isNotBlank()) Text(title, style = Theme.caption, color = Theme.secondary)
        GlassMenu(open, { open = false }, options.map { (code, name) ->
            BookAction(name, checked = code == value) { select(code) }
        }) {
            Row(Modifier.clip(CircleShape).clickable { open = true }.heightIn(min = 48.dp).padding(horizontal = 4.dp),
                verticalAlignment = Alignment.CenterVertically) {
                if (globe) Icon(Icons.Default.Language, "Language", Modifier.padding(end = 4.dp).size(20.dp), tint = LocalAccent.current)
                val name = options.find { it.first == value }?.second ?: value
                Text(if (!globe) name else if (value.isEmpty()) "All" else value.uppercase(), color = LocalAccent.current)
                Icon(Icons.Default.UnfoldMore, null, Modifier.size(16.dp), tint = LocalAccent.current)
            }
        }
    }
}

data class ReleaseRow(val release: Release?, val orbit: Orbit?, val isChapter: Boolean) {
    val id get() = release?.let { "release/" + it.id } ?: "orbit/${orbit?.orbit ?: 0}"
    val title get() = release?.title ?: orbit?.title.orEmpty()
    val displayTitle get() = release?.display?.name?.takeIf { it.isNotEmpty() }
        ?: listOf(title, release?.label.orEmpty()).filter { it.isNotEmpty() }.joinToString(" · ")
    val source get() = release?.source ?: orbit?.source.orEmpty()
    /** Where the post comes from, as the filter and the card name it. */
    val origin get() = release?.display?.source?.takeIf { it.isNotEmpty() } ?: source
    val language get() = release?.lang ?: orbit?.lang
    val number get() = release?.chapterNumber ?: orbit?.chapterNumber
    val size get() = release?.size ?: orbit?.size ?: 0L
    val match get() = release?.match ?: orbit?.match
    val status get() = if (isChapter) "chapter" else match?.status.orEmpty()
    val trusted get() = status in listOf("confirmed", "plausible", "title", "edition", "library", "chapter")
    val format get() = if (isChapter) "CBZ" else find("""\b(m4b|mp3|m4a|flac|opus|epub|pdf|mobi|azw3|cbz|cbr)\b""")
    val quality get() = if (isChapter) "" else
        find("""\b(320\s?kbps|256\s?kbps|192\s?kbps|128\s?kbps|64\s?kbps|lossless|hi.?res|retail|abridged|unabridged|1080p|4k)\b""")

    private fun find(pattern: String) =
        Regex(pattern, RegexOption.IGNORE_CASE).find(title)?.value?.uppercase() ?: "Unknown"

    val evidence: String get() {
        val issues = match?.issues.orEmpty().joinToString(" · ")
        return when (status) {
            "chapter" -> listOfNotNull("Source", release?.group?.takeIf { it != language },
                release?.pages?.takeIf { it > 0 }?.let { "$it pages" }).filter { it.isNotEmpty() }.joinToString(" · ")
            "confirmed" -> "Author and year match"
            "plausible" -> "Author matches · Year unverified"
            "edition" -> "Check edition · $issues"
            "title" -> "Title matches · $issues"
            "library" -> "In your library"
            else -> "Uncertain · $issues"
        }
    }

    val summary get() = listOf(source, languageName(language).orEmpty(), format, quality,
        if (size > 0) String.format(Locale.US, "%.2f GB", size / 1_073_741_824.0) else "")
        .filter { it.isNotEmpty() }.joinToString(" · ")
}

private data class Feed(val entry: AidokuEntry, val offset: Int)

private val chapterPattern = Regex("""^[0-9]{1,6}(\.[0-9]{1,3})?$""")

private fun normalize(number: String?): String? {
    if (number == null || !chapterPattern.matches(number)) return null
    val parts = number.split(".")
    val whole = parts[0].toIntOrNull() ?: return null
    val decimal = parts.getOrNull(1)?.trimEnd('0').orEmpty()
    return if (decimal.isEmpty()) "$whole" else "$whole.$decimal"
}

/** Indexer and extension releases for one catalog book, plus the manga chapter menu. */
class SourceState {
    var rows by mutableStateOf<List<ReleaseRow>>(emptyList())
        private set
    var searching by mutableStateOf(true)
        private set
    var loadingMore by mutableStateOf(false)
        private set
    var warnings by mutableStateOf<List<String>>(emptyList())
        private set
    private var moreFeeds by mutableStateOf<List<Feed>>(emptyList())
    var menuBusy by mutableStateOf(true)
        private set
    var menuWarnings by mutableStateOf<List<String>>(emptyList())
        private set
    var specials by mutableStateOf<List<ReleaseRow>>(emptyList())
        private set
    private var hosted by mutableStateOf<Set<String>>(emptySet())
    private var known by mutableStateOf<Set<String>>(emptySet())

    val hasMore get() = moreFeeds.isNotEmpty()
    val busy get() = searching || loadingMore

    fun chapterNumbers(newest: Boolean): List<String> {
        val numbers = (known + hosted).toMutableSet()
        val last = numbers.mapNotNull { it.toDoubleOrNull() }.filter { it <= 5000 }.maxOrNull()?.toInt() ?: 0
        (1..last).forEach { numbers.add("$it") }
        val sorted = numbers.sortedBy { it.toDoubleOrNull() ?: 0.0 }
        return if (newest) sorted.reversed() else sorted
    }

    fun missing(number: String) = !menuBusy && hosted.isNotEmpty() && number !in hosted

    private fun warn(message: String) {
        if (message !in warnings) warnings = warnings + message
    }

    private fun menuWarn(message: String) {
        if (message !in menuWarnings) menuWarnings = menuWarnings + message
    }

    private fun append(incoming: List<ReleaseRow>, kind: BookKind) {
        val seen = rows.map { it.id }.toMutableSet()
        var next = rows + incoming.filter { seen.add(it.id) }
        if (kind == BookKind.manga) incoming.forEach { remember(it.number, if (it.isChapter) it else null) }
        if (kind == BookKind.manga || kind == BookKind.comic)
            next = next.sortedBy { it.number?.toDoubleOrNull() ?: Double.MAX_VALUE }
        rows = next
    }

    private fun remember(number: String?, special: ReleaseRow?) {
        val value = normalize(number)
        if (value != null) {
            hosted = hosted + value
        } else {
            val release = special?.release ?: return
            if (release.id.isNotEmpty() && specials.none { it.source == special.source && it.title == special.title })
                specials = specials + special
        }
    }

    suspend fun find(book: Book, language: String, chapter: String, model: AppModel) {
        rows = emptyList()
        warnings = emptyList()
        moreFeeds = emptyList()
        searching = true
        loadingMore = false
        try {
            val complete = kotlinx.coroutines.withTimeoutOrNull(60_000) {
                coroutineScope {
                    launch { indexers(book, language, chapter, model) }
                    if (book.kind == BookKind.manga || book.kind == BookKind.comic) launch {
                        try {
                            val entries = model.client.aidokuSources().entries
                            feeds(entries.map { Feed(it, 0) }, book, language, chapter, model)
                        } catch (e: CancellationException) { throw e }
                        catch (e: Exception) { if (!model.expired(e)) warn("Manga sources · " + errorMessage(e)) }
                    }
                }
                true
            }
            if (complete != true) warn("Some sources took too long to respond.")
        } finally { searching = false }
    }

    private suspend fun indexers(book: Book, language: String, chapter: String, model: AppModel) {
        val kind = if (book.kind == BookKind.manga) BookKind.comic else book.kind
        try {
            val response = model.client.search(book.title, kind, language, book.id,
                if (book.kind == BookKind.manga) chapter else "", model.theme.languageFallback)
            response.warnings.forEach(::warn)
            append(response.results.mapNotNull { result ->
                when (result) {
                    is SearchResult.Release -> result.item.takeIf { it.kind == kind && it.match != null }
                        ?.let { ReleaseRow(it, null, false) }
                    is SearchResult.Library -> null
                }
            }, book.kind)
        } catch (e: CancellationException) { throw e }
        catch (e: Exception) { if (!model.expired(e)) warn("Indexer search · " + errorMessage(e)) }
    }

    suspend fun more(book: Book, language: String, chapter: String, model: AppModel) {
        if (busy || !hasMore) return
        val next = moreFeeds
        moreFeeds = emptyList()
        loadingMore = true
        try {
            if (kotlinx.coroutines.withTimeoutOrNull(60_000) { feeds(next, book, language, chapter, model) } == null)
                warn("Some sources took too long to respond.")
        } finally { loadingMore = false }
    }

    private suspend fun feeds(all: List<Feed>, book: Book, language: String, chapter: String, model: AppModel) {
        // Three sources at a time keeps the server and the indexers responsive.
        for (group in all.chunked(3)) coroutineScope {
            group.forEach { feed ->
                launch {
                    try {
                        val response = model.client.chapters(book.id, language, feed.offset, feed.entry.id, chapter)
                        response.warnings.forEach(::warn)
                        append(response.rows.filterIsInstance<ChapterRow.Chapter>().map { it.item }
                            .filter { it.id.isNotEmpty() }.map { ReleaseRow(it, null, true) }, book.kind)
                        if (response.more && feed.offset < 9900)
                            moreFeeds = moreFeeds + Feed(feed.entry, feed.offset + 100)
                    } catch (e: CancellationException) { throw e }
                    catch (e: Exception) {
                        if (!model.expired(e)) {
                            warn("Manga sources · " + if (feed.offset == 0) "${feed.entry.name} unavailable" else errorMessage(e))
                            if (feed.offset > 0) moreFeeds = moreFeeds + feed
                        }
                    }
                }
            }
        }
    }

    suspend fun browse(book: Book, language: String, model: AppModel) {
        known = emptySet()
        hosted = emptySet()
        specials = emptyList()
        menuWarnings = emptyList()
        menuBusy = true
        try {
            val complete = kotlinx.coroutines.withTimeoutOrNull(45_000) {
                coroutineScope {
                    launch {
                        try { known = model.client.chapterList(book.id).numbers.mapNotNull(::normalize).toSet() }
                        catch (e: CancellationException) { throw e }
                        catch (e: Exception) { if (!model.expired(e)) menuWarn("chapter list") }
                    }
                    try {
                        for (group in model.client.aidokuSources().entries.chunked(3)) coroutineScope {
                            group.forEach { source -> launch { menu(source, book, language, model) } }
                        }
                    } catch (e: CancellationException) { throw e }
                    catch (e: Exception) { if (!model.expired(e)) menuWarn(errorMessage(e)) }
                }
                true
            }
            if (complete != true) menuWarn("Some chapter sources took too long to respond.")
        } finally { menuBusy = false }
    }

    private suspend fun menu(source: AidokuEntry, book: Book, language: String, model: AppModel) {
        try {
            for (offset in 0 until 10_000 step 100) {
                val page = model.client.chapters(book.id, language, offset, source.id, menu = true)
                page.warnings.forEach(::menuWarn)
                page.rows.forEach { row ->
                    when (row) {
                        is ChapterRow.Menu -> remember(row.item.chapterNumber, null)
                        is ChapterRow.Chapter -> remember(row.item.chapterNumber, ReleaseRow(row.item, null, true))
                    }
                }
                if (!page.more) return
            }
        } catch (e: CancellationException) { throw e }
        catch (e: Exception) { if (!model.expired(e)) menuWarn(source.name) }
    }
}

fun catalogSourceKey(release: Release) =
    listOf(release.source, release.title, release.size.toString(), release.lang.orEmpty(), release.chapterNumber.orEmpty())
        .joinToString("\u001e")

fun lastCatalogSource(model: AppModel, catalogId: String) =
    model.app.storage.getString("aio.lastSource.${model.accountID}.$catalogId", null)

fun saveLastCatalogSource(model: AppModel, catalogId: String, release: Release) {
    model.app.storage.edit().putString("aio.lastSource.${model.accountID}.$catalogId", catalogSourceKey(release)).apply()
}

fun switchingCatalogSource(model: AppModel, book: Book, release: Release, owned: Boolean): Boolean {
    if (!owned) return false
    val last = lastCatalogSource(model, book.id) ?: return false
    return last != catalogSourceKey(release)
}

fun transferLabel(release: Release, catalog: CatalogController, another: Boolean = false, audio: Boolean = false): String {
    if (catalog.transferBusy(release)) return "Opening…"
    if (catalog.job(release) != null && catalog.job(release)?.committed != true && catalog.job(release)?.active != true)
        return "Try again"
    return if (audio) "Listen" else "Read"
}

@Composable
fun JobProgress(job: me.febsho.aiobooks.kit.Job) {
    val track = Color.White.copy(alpha = .1f)
    val progress = job.progress?.takeIf { it.isFinite() }
    if (progress != null) {
        val shown by animateFloatAsState((progress / 100).toFloat().coerceIn(0f, 1f), tween(300), label = "job")
        Box(Modifier.fillMaxWidth().height(4.dp).clip(CircleShape).background(track)) {
            Box(Modifier.fillMaxHeight().fillMaxWidth(shown).background(LocalAccent.current))
        }
    } else {
        val phase = if (LocalReducedMotion.current) .5f else {
            val transition = rememberInfiniteTransition(label = "pending")
            transition.animateFloat(0f, 1f, infiniteRepeatable(tween(1400, easing = LinearEasing)), label = "phase").value
        }
        BoxWithConstraints(Modifier.fillMaxWidth().height(4.dp).clip(CircleShape).background(track)) {
            val segment = maxWidth * .28f
            Box(Modifier.offset(x = (maxWidth + segment) * phase - segment).width(segment).fillMaxHeight()
                .clip(CircleShape).background(LocalAccent.current))
        }
    }
}

private val cardShape = RoundedCornerShape(15.dp)
private fun Modifier.card() = fillMaxWidth().clip(cardShape).background(Color.White.copy(alpha = .06f)).padding(14.dp)

/** Chapter grid (manga) followed by the filtered release list. */
fun LazyListScope.sourcePanel(
    model: AppModel, book: Book, state: SourceState,
    origin: String, setOrigin: (String) -> Unit,
    format: String, setFormat: (String) -> Unit,
    quality: String, setQuality: (String) -> Unit,
    uncertain: Boolean, setUncertain: (Boolean) -> Unit,
    selected: String, pick: (String) -> Unit,
    rescan: () -> Unit, more: () -> Unit, review: (ReleaseRow) -> Unit,
    heading: Boolean = true,
) {
    if (book.kind == BookKind.manga && (state.menuBusy || state.chapterNumbers(false).isNotEmpty() || state.specials.isNotEmpty())) {
        item("chapters") { ChapterMenuGrid(model, state, selected, pick, review, model.owned(book) != null) }
    }
    item("sources-heading") {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            if (heading) Heading(if (selected.isEmpty()) "Sources" else "Sources · Chapter $selected", Modifier.weight(1f))
            else if (selected.isNotEmpty()) Heading("Chapter $selected", Modifier.weight(1f))
            else Spacer(Modifier.weight(1f))
            GlassButton(rescan, enabled = !state.busy) {
                Icon(Icons.Default.Refresh, null, Modifier.size(18.dp))
                Spacer(Modifier.width(6.dp))
                Text("Search again")
            }
        }
    }
    item("sources-filters") {
        val formats = state.rows.map { it.format }.filter { it.isNotEmpty() }.distinct()
        val qualities = state.rows.map { it.quality }.filter { it.isNotEmpty() }.distinct()
        Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(Color.White.copy(alpha = .055f))
            .padding(12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            FlowRow(horizontalArrangement = Arrangement.spacedBy(16.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                MenuPicker("Language", model.theme.language, catalogLanguages) { model.theme.language = it }
                val origins = state.rows.map { it.origin }.filter { it.isNotEmpty() }.distinct()
                MenuPicker("Source", origin, listOf("" to "All sources") + origins.map { it to it }, select = setOrigin)
                MenuPicker("Format", format, listOf("" to "All formats") + formats.map { it to it }, select = setFormat)
                MenuPicker("Quality", quality, listOf("" to "All quality levels") + qualities.map { it to it }, select = setQuality)
            }
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text("Show uncertain matches", Modifier.weight(1f), fontSize = 14.sp)
                IOSSwitch(uncertain, setUncertain)
            }
        }
    }
    val trusted = state.rows.count { it.trusted }
    item("sources-summary") {
        Secondary((listOf("$trusted potential ${if (trusted == 1) "match" else "matches"} · ${state.rows.size} total", if (state.busy) "Searching …" else "") +
            state.warnings).filter { it.isNotEmpty() }.joinToString(" · "))
    }
    if (model.catalog.opening.isNotEmpty()) item("sources-opening") {
        Column(Modifier.card(), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(model.catalog.opening, fontWeight = FontWeight.SemiBold)
            val job = model.catalog.jobs.firstOrNull { it.active }
            if (job?.progress != null) LinearProgressIndicator(progress = { (job.progress ?: 0.0).toFloat() / 100f }, modifier = Modifier.fillMaxWidth())
            else LinearProgressIndicator(Modifier.fillMaxWidth())
            job?.detail?.takeIf { it.isNotEmpty() }?.let { Secondary(it) }
        }
    }
    val all = uncertain || (!state.busy && trusted == 0)
    val last = lastCatalogSource(model, book.id)
    val rows = state.rows.filter {
        (all || it.trusted) && (origin.isEmpty() || it.origin == origin) && (format.isEmpty() || it.format == format) && (quality.isEmpty() || it.quality == quality)
    }.sortedByDescending { row -> row.release?.let(::catalogSourceKey) == last }
    if (rows.isEmpty()) item("sources-empty") {
        if (state.busy) LoadingView("Searching connected sources …")
        else Secondary(if (state.rows.isEmpty()) "No matching releases. Check your sources or try another search."
            else "Check filters or show uncertain matches.")
    }
    items(rows, key = { it.id }) { row -> ReleaseCard(model, book, row, review) }
    if (state.hasMore || state.loadingMore) item("sources-more") {
        GlassButton(more, enabled = !state.busy) { Text("Load more chapters") }
    }
}

@Composable
private fun ReleaseCard(model: AppModel, book: Book, row: ReleaseRow, review: (ReleaseRow) -> Unit) {
    Column(Modifier.card(), verticalArrangement = Arrangement.spacedBy(9.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(row.displayTitle, Modifier.weight(1f), fontWeight = FontWeight.SemiBold)
            if (row.release?.let(::catalogSourceKey) == lastCatalogSource(model, book.id))
                Secondary("Last used")
        }
        val description = row.release?.display?.description.orEmpty()
        if (description.isNotEmpty()) {
            Text(description, style = Theme.caption, color = Theme.secondary)
            if (row.status !in listOf("confirmed", "plausible", "title", "chapter"))
                Text(row.evidence, style = Theme.caption, fontWeight = FontWeight.Medium)
        } else {
            Text(row.summary, style = Theme.caption, color = Theme.secondary)
            Text(row.evidence, style = Theme.caption, fontWeight = FontWeight.Medium)
        }
        row.match?.sourceYears?.takeIf { description.isEmpty() && it.isNotEmpty() }?.let {
            Text("Source year " + it.joinToString(", "), style = Theme.caption, color = Theme.secondary)
        }
        val release = row.release
        if (release != null) {
            if (model.catalog.transferBusy(release)) Secondary("Preparing stream…")
            GlassButton({ review(row) }, prominent = true, enabled = !model.catalog.transferBusy(release)) {
                Text(transferLabel(release, model.catalog, audio = book.kind == BookKind.audio))
            }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun ChapterMenuGrid(model: AppModel, state: SourceState, selected: String, pick: (String) -> Unit,
    review: (ReleaseRow) -> Unit, another: Boolean) {
    var newest by remember { mutableStateOf(false) }
    val numbers = state.chapterNumbers(newest)
    Column(verticalArrangement = Arrangement.spacedBy(11.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Heading("Chapters", Modifier.weight(1f))
            GlassButton({ newest = !newest }) {
                Icon(Icons.Default.SwapVert, null, Modifier.size(18.dp))
                Spacer(Modifier.width(6.dp))
                Text(if (newest) "Newest first" else "Oldest first")
            }
        }
        if (numbers.isNotEmpty()) SearchPicker("Choose a chapter", numbers, selected, label = { "Chapter $it" },
            note = { if (state.missing(it)) "Not on your sources yet · searches the indexers" else "" }, pick = pick)
        state.specials.forEach { row ->
            val release = row.release ?: return@forEach
            Column(Modifier.card(), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                Text(row.title)
                GlassButton({ review(row) }, enabled = !model.catalog.transferBusy(release)) {
                    Text(transferLabel(release, model.catalog))
                }
            }
        }
        if (numbers.isNotEmpty()) Secondary("${numbers.size} chapters")
        if (state.menuBusy) Secondary("Loading …")
        if (state.menuWarnings.isNotEmpty()) Secondary("Unavailable: " + state.menuWarnings.joinToString(", "))
    }
}

private data class Verdict(val title: String, val note: String, val icon: androidx.compose.ui.graphics.vector.ImageVector,
    val risky: Boolean)

/** Full screen "Is this the right edition?" check before anything is sent to the download client. */
@Composable
fun ReviewView(model: AppModel, book: Book, row: ReleaseRow, language: String, dismiss: () -> Unit) {
    val release = row.release ?: return
    var result by remember { mutableStateOf<DownloadReview?>(null) }
    var failure by remember { mutableStateOf<String?>(null) }
    var retry by remember { mutableIntStateOf(0) }
    var fallback by remember { mutableStateOf(false) }
    var submitted by remember { mutableStateOf(false) }
    var files by remember { mutableStateOf(false) }
    var showing by remember { mutableStateOf(true) }
    DisposableEffect(Unit) { onDispose { showing = false } }
    val allowsFallback = book.kind != BookKind.manga && release.source.startsWith("Usenet")
    val owned = model.owned(book) != null
    var alreadyExists by remember(release.id) { mutableStateOf(false) }
    val another = alreadyExists || switchingCatalogSource(model, book, release, owned)
    val selection = ReleaseSelection(release.id, book.id, language, another = another)

    LaunchedEffect(retry, selection) {
        result = null
        failure = null
        fallback = false
        try {
            val check = kotlinx.coroutines.withTimeoutOrNull(60_000) { model.client.reviewDownload(selection) }
            if (check == null) failure = "The release check took too long."
            else if (check.reviewId.isEmpty()) failure = "Invalid server response" else result = check
        } catch (e: CancellationException) { throw e }
        catch (e: ClientError.http) {
            if (e.status == 409 && e.exists && !selection.another) alreadyExists = true
            else { model.expired(e); failure = errorMessage(e) }
        } catch (e: Exception) { model.expired(e); failure = errorMessage(e) }
    }

    val mismatches = result?.fields.orEmpty().filter { it.verdict == "mismatch" }.map { it.field }
    val verdict = failure?.let { Verdict("Unable to check this release", it, Icons.Default.Warning, true) }
        ?: if (mismatches.isNotEmpty()) Verdict("Check the differences",
            mismatches.joinToString(", ") + " · Review before opening.", Icons.Default.Warning, true)
        else when (row.status) {
            "confirmed" -> Verdict("Title, author and year match", "The source details match the catalog.",
                Icons.Default.CheckCircle, false)
            "plausible" -> Verdict("Title and author match", "Publication year unverified.", Icons.Default.DragHandle, false)
            "title" -> Verdict("Title matches", "Author or edition unverified.", Icons.Default.DragHandle, false)
            "edition" -> Verdict("Check the edition", "Compare the volume and publication year.", Icons.Default.Warning, true)
            "chapter" -> Verdict("Check the chapter", "Check the chapter number and language for this series.",
                Icons.Default.SubdirectoryArrowRight, false)
            else -> Verdict("Uncertain match", "This may be a different work.", Icons.Default.Warning, true)
        }.let { base ->
            val issues = release.match?.issues.orEmpty()
            if (issues.isEmpty()) base else base.copy(note = issues.joinToString(" · "))
        }

    fun openSource(check: DownloadReview) {
        if (submitted || model.catalog.transferBusy(release)) return
        submitted = true
        model.catalog.submit(release, selection, check.reviewId, allowsFallback && fallback, model) { error ->
            submitted = false
            when {
                !showing -> error?.let(model::report)
                error == null -> dismiss()
                error is ClientError.http && error.status == 409 && error.exists && !selection.another ->
                    alreadyExists = true
                else -> {
                    model.expired(error)
                    failure = errorMessage(error)
                }
            }
        }
    }
    LaunchedEffect(result, selection) {
        val checked = result ?: return@LaunchedEffect
        if (!another && !verdict.risky && failure == null) openSource(checked)
    }

    Dialog(dismiss, DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) {
        Column(Modifier.fillMaxSize().background(Color(0xff0e0e10)).systemBarsPadding(),
            horizontalAlignment = if (LocalBookWindow.current.wide) Alignment.CenterHorizontally else Alignment.Start) {
            Row(Modifier.adaptiveWidth(FormWidth).fillMaxWidth().padding(horizontal = 12.dp, vertical = 6.dp),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                GlassIconButton(Icons.Default.ArrowBack, "Back", dismiss)
                Text("Review source", Modifier.weight(1f), fontWeight = FontWeight.SemiBold)
            }
            Column(Modifier.weight(1f).adaptiveWidth(FormWidth).verticalScroll(rememberScrollState()).padding(20.dp),
                verticalArrangement = Arrangement.spacedBy(16.dp)) {
                Text("Is this the right edition?", style = Theme.bookHeading)
                Column(Modifier.card(), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text("Catalog", color = Theme.secondary, fontWeight = FontWeight.SemiBold, fontSize = 14.sp)
                    Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
                        model.Cover(book.cover, book.title, book.author, book.kind, Modifier.width(64.dp), pixelLimit = 320)
                        Column {
                            Text(book.title, fontWeight = FontWeight.SemiBold)
                            Secondary(book.author.ifEmpty { "Unknown author" })
                            Secondary(book.kind.label() + (catalogText(book.year)?.let { " · $it" } ?: ""))
                        }
                    }
                }
                Column(Modifier.card(), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Text("Source", color = Theme.secondary, fontWeight = FontWeight.SemiBold, fontSize = 14.sp)
                    Text(row.displayTitle, fontWeight = FontWeight.SemiBold)
                    Secondary(release.source)
                    val evidence = listOf(release.sourceAuthor.orEmpty(), release.match?.sourceYears.orEmpty().joinToString(", "))
                        .filter { it.isNotEmpty() }
                    if (evidence.isNotEmpty()) Text(evidence.joinToString(" · "), fontSize = 14.sp)
                }
                Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp))
                    .background((if (verdict.risky) Color(0xffff9f0a) else LocalAccent.current).copy(alpha = .17f))
                    .padding(14.dp), verticalArrangement = Arrangement.spacedBy(5.dp)) {
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                        Icon(verdict.icon, null)
                        Text(verdict.title, fontWeight = FontWeight.SemiBold)
                    }
                    Text(verdict.note, fontSize = 14.sp)
                }
                Column(verticalArrangement = Arrangement.spacedBy(7.dp)) {
                    Fact("Language", languageName(release.lang) ?: "Not specified")
                    Fact("Format", listOf(row.format, row.quality.takeIf { it != "Unknown" }.orEmpty())
                        .filter { it.isNotEmpty() }.joinToString(" · "))
                    if (row.isChapter) {
                        release.pages?.takeIf { it > 0 }?.let { Fact("Pages", "$it") }
                        if (release.lang.isNullOrEmpty()) release.group?.takeIf { it.isNotEmpty() }?.let { Fact("Group", it) }
                    } else if (release.size > 0) {
                        val gib = release.size >= 1_073_741_824L
                        val amount = release.size / if (gib) 1_073_741_824.0 else 1_048_576.0
                        Fact("Size", java.text.DecimalFormat("#,##0.##", java.text.DecimalFormatSymbols(Locale.US))
                            .format(amount) + if (gib) " GiB" else " MiB")
                    }
                }
                val check = result
                if (check == null) {
                    if (failure == null) LoadingView("Comparing release details …")
                } else {
                    Comparison("Field", "Requested", "Release", null, true)
                    check.fields.forEach { field ->
                        HorizontalDivider(color = Color.White.copy(alpha = .12f))
                        fun show(value: Any?, fallbackText: String): String {
                            val text = catalogText(value) ?: return fallbackText
                            return if (field.field == "Language") languageName(text) ?: text else text
                        }
                        Comparison(field.field, show(field.requested, "Not set"), show(field.release, "Not provided"),
                            field.verdict, false)
                    }
                    HorizontalDivider(color = Color.White.copy(alpha = .12f))
                    val count = check.fileCount ?: 0
                    Row(Modifier.fillMaxWidth().clickable { files = !files }.padding(vertical = 6.dp),
                        verticalAlignment = Alignment.CenterVertically) {
                        Text(if (count > 0) "Files · $count" else "File list unavailable", Modifier.weight(1f),
                            color = LocalAccent.current)
                        Icon(if (files) Icons.Default.ExpandLess else Icons.Default.ExpandMore, null, tint = LocalAccent.current)
                    }
                    if (files) Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        if (check.files.isEmpty()) Text(
                            "This source does not list files before download. Only the release details can be checked now.",
                            fontSize = 14.sp)
                        else {
                            check.files.forEach { Text(it, fontSize = 14.sp) }
                            if (check.files.size < count) Secondary("Showing the first ${check.files.size} files.")
                        }
                    }
                    Column(verticalArrangement = Arrangement.spacedBy(5.dp)) {
                        Text("Save as", color = Theme.secondary, fontWeight = FontWeight.SemiBold, fontSize = 14.sp)
                        Text(check.saveAs, fontFamily = FontFamily.Monospace)
                    }
                }
            }
            GlassSurface(Modifier.adaptiveWidth(FormWidth).padding(horizontal = 16.dp, vertical = 8.dp).fillMaxWidth(), RoundedCornerShape(20.dp)) {
                Column(Modifier.fillMaxWidth().padding(12.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    if (allowsFallback) Row(verticalAlignment = Alignment.CenterVertically) {
                        Text("If this fails, try up to two other matching Usenet releases", Modifier.weight(1f), fontSize = 14.sp)
                        IOSSwitch(fallback, { fallback = it }, enabled = !submitted)
                    }
                    val check = result
                    when {
                        failure != null -> GlassButton({ retry++ }, prominent = true) { Text("Retry check") }
                        check == null -> GlassButton({}, prominent = true, enabled = false) { Text("Checking release …") }
                        else -> GlassButton({
                            openSource(check)
                        }, prominent = true, enabled = !submitted && !model.catalog.transferBusy(release)) {
                            Text(when {
                                submitted -> "Submitting…"
                                verdict.risky && book.kind == BookKind.audio -> "Listen anyway"
                                verdict.risky -> "Read anyway"
                                book.kind == BookKind.audio -> "Listen"
                                else -> "Read"
                            })
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun Fact(key: String, value: String) {
    Row(horizontalArrangement = Arrangement.spacedBy(14.dp)) {
        Text(key, Modifier.width(90.dp), color = Theme.secondary, fontSize = 14.sp)
        Text(value, fontSize = 14.sp)
    }
}

@Composable
private fun Comparison(field: String, requested: String, release: String, verdict: String?, header: Boolean) {
    val weight = if (header) FontWeight.Bold else FontWeight.Normal
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Text(field, Modifier.weight(.8f), fontWeight = FontWeight.SemiBold, fontSize = 14.sp)
        Text(requested, Modifier.weight(1f), fontWeight = weight, fontSize = 14.sp)
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(release, fontWeight = weight, fontSize = 14.sp)
            if (!header) when (verdict) {
                "match" -> Text("✓ Match", color = Theme.secondary, fontSize = 13.sp)
                "mismatch" -> Text("! Different", fontWeight = FontWeight.SemiBold, fontSize = 13.sp)
                else -> Text("– Unverified", color = Theme.secondary, fontSize = 13.sp)
            }
        }
    }
}
