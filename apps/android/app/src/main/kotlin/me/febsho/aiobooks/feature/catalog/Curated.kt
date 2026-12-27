package me.febsho.aiobooks.feature.catalog

import android.os.SystemClock
import androidx.compose.animation.Crossfade
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.CubicBezierEasing
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Image
import androidx.compose.foundation.border
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.PagerDefaults
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.pager.PagerSnapDistance
import androidx.compose.foundation.interaction.collectIsDraggedAsState
import androidx.compose.foundation.gestures.snapping.SnapPosition
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.ui.draw.blur
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.layout.boundsInWindow
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntOffset
import kotlin.math.abs
import kotlin.math.roundToInt
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items as gridItems
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.unit.dp
import java.time.Year
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonPrimitive
import me.febsho.aiobooks.core.*
import me.febsho.aiobooks.design.*
import me.febsho.aiobooks.kit.*
import me.febsho.aiobooks.shell.*

private data class Deck(
    val title: String, val books: List<Book>, val tally: String, val description: String = "",
    val icon: ImageVector? = null, val color: Color? = null, val prompt: RecommendationPrompt? = null,
)

private val prompts = listOf(
    Triple(RecommendationPrompt.favorite, "Which story stays with you?", "The one you keep coming back to."),
    Triple(RecommendationPrompt.surprise, "What deserves more attention?", "Share a hidden gem from the catalog."),
    Triple(RecommendationPrompt.escape, "Where would you spend a weekend?", "Pick a world you could disappear into."),
    Triple(RecommendationPrompt.starter, "Where should a newcomer begin?", "Choose a first title for a friend."),
)

private val publishers = listOf("Marvel", "DC", "Image Comics", "Dark Horse", "IDW", "BOOM! Studios", "Fantagraphics", "Dynamite", "Archie")

private class Genre(val name: String, val pattern: String, val color: Long, val icon: ImageVector)
private val genres = listOf(
    Genre("Fantasy", "fantasy|dragons|magic", 0xff7353ee, Icons.Default.AutoAwesome),
    Genre("Mystery", "mystery|mysteries|crime|clues|noir|beneath the surface", 0xff007bd2, Icons.Default.Search),
    Genre("Romance", "love|hearts racing", 0xffee3867, Icons.Default.Favorite),
    Genre("Sci-Fi", "spaceship|tomorrow|time loops|beyond earth|alien|future", 0xff445ad9, Icons.Default.RocketLaunch),
    Genre("Adventure", "adventure|unknown|high seas|last mission|mask", 0xff008974, Icons.Default.Terrain),
    Genre("Horror", "ghost|midnight|strange encounters|shadows in the hall|demons", 0xffa13881, Icons.Default.Bedtime),
    Genre("Biography", "lives|true stories", 0xffbe5a14, Icons.Default.Person),
    Genre("Thrillers", "thriller|one more night", 0xffb53545, Icons.Default.Bolt),
)

private fun year(book: Book) = runCatching { book.year?.let { it.toString().trim('"').toInt() } }.getOrNull() ?: 0
private fun titles(n: Int) = "$n ${if (n == 1) "title" else "titles"}"

private val chartPrefixes = listOf("Most Popular", "Trending", "Voices Around the World", "Top 10", "Popular")
private val randomPrefixes = chartPrefixes + listOf("Apple Books", "Masterpieces")

private fun popular(groups: List<CatalogGroup>): List<Book> =
    chartPrefixes.firstNotNullOfOrNull { name ->
        groups.firstOrNull { it.title.startsWith(name) && it.items.isNotEmpty() }?.items
    } ?: groups.firstOrNull()?.items.orEmpty()

internal fun randomPool(kind: BookKind, groups: List<CatalogGroup>): List<Book> =
    groups.filter { group -> randomPrefixes.any { group.title.startsWith(it) } }
        .flatMap { it.items }.filter { it.kind == kind }
        .ifEmpty { groups.flatMap { it.items }.filter { it.kind == kind } }
        .distinctBy { it.id }

@Composable
internal fun DiscoveryHero(model: AppModel, groups: List<CatalogGroup>) {
    val picks = remember(groups) { popular(groups).distinctBy { it.id }.take(8) }
    if (picks.isEmpty()) return
    val pager = rememberPagerState { picks.size }
    val scope = rememberCoroutineScope()
    var visible by remember { mutableStateOf(false) }
    var touching by remember { mutableStateOf(false) }
    val dragged by pager.interactionSource.collectIsDraggedAsState()
    val calm = LocalReducedMotion.current
    val playing = visible && !touching && !dragged && !pager.isScrollInProgress && !calm && !LocalEffectsPaused.current
    val selected = pager.settledPage.coerceIn(picks.indices)
    val coverArt = remember(picks.map { it.cover }) { mutableStateMapOf<String, ImageBitmap>() }
    val palette = remember(picks.map { it.cover }) { mutableStateMapOf<String, Color>() }
    var direction by remember(picks.map { it.id }) { mutableIntStateOf(1) }
    LaunchedEffect(picks) {
        picks.forEach { book -> launch {
            val art = model.catalog.artwork(book.cover, book.title, model, 320)
            if (art != null) {
                coverArt[book.id] = art
                artworkColors(art).firstOrNull()?.let { palette[book.id] = it }
            }
        } }
    }
    LaunchedEffect(playing, selected, picks.size) {
        if (playing && picks.size > 1) {
            delay(7000)
            direction = when (selected) {
                0 -> 1
                picks.lastIndex -> -1
                else -> direction
            }
            pager.animateScrollToPage(selected + direction, animationSpec = Motion.spring(.55f, .08f))
        }
    }
    val shape = RoundedCornerShape(28.dp)
    BoxWithConstraints(Modifier.widthIn(max = 1200.dp).fillMaxWidth()
        .onGloballyPositioned { visible = it.boundsInWindow().height >= it.size.height * .2f }
        .pointerInput(Unit) {
            awaitEachGesture {
                awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Initial)
                touching = true
                try {
                    do {
                        val pressed = awaitPointerEvent(PointerEventPass.Initial).changes.any { it.pressed }
                    } while (pressed)
                } finally { touching = false }
            }
        }, contentAlignment = Alignment.BottomCenter) {
        val wide = LocalBookWindow.current.wide && maxWidth >= 600.dp
        val current = pager.currentPage.coerceIn(picks.indices)
        val fraction = pager.currentPageOffsetFraction
        val neighbor = (current + if (fraction < 0f) -1 else 1).coerceIn(picks.indices)
        val accent = LocalAccent.current
        val background = palette[picks[current].id] ?: accent
        val next = palette[picks[neighbor].id] ?: background
        val blended = androidx.compose.ui.graphics.lerp(background, next, if (calm) 0f else abs(fraction))
        Box(Modifier.matchParentSize().background(Brush.verticalGradient(listOf(blended.copy(alpha = .4f), Color.Transparent))))
        HorizontalPager(pager, Modifier.fillMaxWidth(), contentPadding = PaddingValues(horizontal = if (wide) 48.dp else 16.dp),
            pageSpacing = if (wide) 14.dp else 8.dp, beyondViewportPageCount = 1, snapPosition = SnapPosition.Center,
            flingBehavior = PagerDefaults.flingBehavior(pager, pagerSnapDistance = PagerSnapDistance.atMost(1),
                snapAnimationSpec = if (calm) androidx.compose.animation.core.snap() else Motion.spring(.42f, .08f)),
            key = { picks[it].id }) { index ->
            val book = picks[index]
            Box(Modifier.fillMaxWidth().graphicsLayer {
                val distance = abs(pager.getOffsetDistanceInPages(index)).coerceIn(0f, 1f)
                val sizeFactor = if (calm) 1f else 1f - .075f * distance
                scaleX = sizeFactor
                scaleY = sizeFactor
            }.shadow(18.dp, shape).clip(shape).border(1.dp, Color.White.copy(alpha = .12f), shape)) {
                HeroSlide(model, book, index + 1, wide, playing && index == selected, coverArt[book.id])
            }
        }
        if (picks.size > 1) Row {
            picks.indices.forEach { index ->
                Box(Modifier.size(28.dp, 40.dp).semantics {
                    contentDescription = "Show title ${index + 1} of ${picks.size}"
                    this.selected = index == selected
                }.clickable {
                    scope.launch {
                        if (calm) pager.scrollToPage(index)
                        else pager.animateScrollToPage(index, animationSpec = Motion.spring(.48f, .08f))
                    }
                }, contentAlignment = Alignment.Center) {
                    Spacer(Modifier.size(if (index == selected) 18.dp else 6.dp, 6.dp)
                        .background(if (index == selected) LocalAccent.current else Color.White.copy(alpha = .45f), CircleShape))
                }
            }
        }
    }
}

@Composable
private fun HeroSlide(model: AppModel, book: Book, rank: Int, wide: Boolean, playing: Boolean, background: ImageBitmap?) {
    val source = "discovery/hero/${book.id}"
    val info by produceState(book, book.id) {
        if (book.description.isBlank() && !book.id.startsWith("apple-") &&
            (book.kind == BookKind.ebook || book.kind == BookKind.comic ||
                book.kind == BookKind.audio && book.id.startsWith("apple:"))) {
            try { value = model.client.detail(book.id).book ?: book }
            catch (e: CancellationException) { throw e }
            catch (e: Exception) { model.expired(e) }
        }
    }
    val drift = remember { Animatable(0f) }
    val calm = LocalReducedMotion.current
    LaunchedEffect(playing, calm) {
        if (calm) drift.snapTo(0f)
        if (playing) {
            var target = if (drift.value >= 1f) 0f else 1f
            while (true) {
                drift.animateTo(target, tween(16000, easing = Motion.easeInOut))
                target = 1f - target
            }
        }
    }
    val accent = LocalAccent.current
    Box(Modifier.fillMaxWidth().clipToBounds(), contentAlignment = Alignment.BottomCenter) {
        Box(Modifier.matchParentSize().background(accent.copy(alpha = .40f))) {
            background?.let { bitmap ->
                Image(bitmap, null, Modifier.fillMaxSize().graphicsLayer {
                    scaleX = 1.25f + drift.value * .18f
                    scaleY = scaleX
                    translationX = size.width * drift.value * .03f
                    translationY = -size.height * drift.value * .03f
                }.blur(32.dp), contentScale = ContentScale.Crop)
            }
            Spacer(Modifier.matchParentSize().background(Brush.verticalGradient(
                0f to Color.Black.copy(alpha = .2f), .6f to Color.Black.copy(alpha = .55f), 1f to Color.Black.copy(alpha = .82f))))
        }
        val cover: @Composable () -> Unit = {
            BoxWithConstraints(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
                val height = minOf(if (wide) 300.dp else 218.dp, maxWidth)
                val width = if (book.kind == BookKind.audio) height else height * .68f
                Box(Modifier.width(width)) {
                    model.Cover(book.cover, book.title, book.author, book.kind,
                        Modifier.fillMaxWidth().shadow(16.dp, RoundedCornerShape(10.dp)), source, pixelLimit = 800)
                    val owned = model.owned(book)
                    if (owned != null) {
                        val count = model.works.versions(owned).size
                        VersionBadge(if (count > 1) "$count versions" else "In library",
                            Modifier.align(Alignment.BottomCenter).padding(5.dp))
                    }
                }
            }
        }
        val copy: @Composable () -> Unit = {
            Column(verticalArrangement = Arrangement.spacedBy(7.dp)) {
                Text("#$rank Popular today", Modifier.background(Color.Black.copy(alpha = .48f), CircleShape)
                    .padding(horizontal = 10.dp, vertical = 5.dp), color = Color.White, style = Theme.bookCaption)
                Text(model.catalogTitle(book), style = Theme.bookHeading, color = Color.White, minLines = 2, maxLines = 2,
                    overflow = TextOverflow.Ellipsis)
                val facts = listOfNotNull(info.author.ifBlank { null }, catalogText(info.year), info.subjects.firstOrNull())
                Text(facts.joinToString(" · "), color = Color.White, minLines = 1, maxLines = 1,
                    style = MaterialTheme.typography.bodyMedium, overflow = TextOverflow.Ellipsis)
                val lines = if (wide) 3 else 2
                Text(info.description, color = Color.White.copy(alpha = .85f), style = MaterialTheme.typography.bodyMedium,
                    minLines = lines, maxLines = lines, overflow = TextOverflow.Ellipsis)
                // On a phone, Details sits exactly in the middle and the bookmark beside it.
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp,
                    if (wide) Alignment.Start else Alignment.CenterHorizontally),
                    verticalAlignment = Alignment.CenterVertically) {
                    // Play opens your own copy at once, and otherwise the page with its sources.
                    GlassButton({
                        model.owned(book)?.let { model.open(it, source) } ?: model.router.detail(book, source)
                    }, prominent = true) { Text(if (book.kind == BookKind.audio) "▶  Play" else "Read") }
                    GlassButton({ model.router.detail(book, source) }) { Text("Details") }
                    WishlistButton(model, book, iconOnly = true)
                }
            }
        }
        val padding = Modifier.fillMaxWidth().heightIn(min = if (wide) 390.dp else 480.dp)
            .padding(start = if (wide) 44.dp else 20.dp, end = if (wide) 44.dp else 20.dp, top = 24.dp, bottom = 46.dp)
        if (wide) Row(padding, horizontalArrangement = Arrangement.spacedBy(34.dp), verticalAlignment = Alignment.Bottom) {
            Box(Modifier.weight(1f)) { copy() }
            Box(Modifier.weight(1.2f).align(Alignment.CenterVertically), contentAlignment = Alignment.Center) { cover() }
        } else Column(padding, horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.SpaceBetween) {
            cover()
            Spacer(Modifier.height(14.dp))
            Box(Modifier.fillMaxWidth()) { copy() }
        }
    }
}

@Composable
internal fun RandomReel(model: AppModel, pool: List<Book>, recent: List<String>,
                       onWinner: (List<String>) -> Unit, detail: (Book) -> Unit) {
    val genres = pool.flatMap { it.genres }.distinct().sorted()
    var genre by remember { mutableStateOf<String?>(null) }
    val selectedGenre = genre?.takeIf { it in genres }
    val filtered = pool.filter { selectedGenre == null || selectedGenre in it.genres }
    val calm = LocalReducedMotion.current
    val haptics = LocalHapticFeedback.current
    var attempt by remember { mutableIntStateOf(0) }
    var winner by remember { mutableStateOf<Book?>(null) }
    var ring by remember { mutableStateOf<List<Book>>(emptyList()) }
    var images by remember { mutableStateOf<Map<String, ImageBitmap?>>(emptyMap()) }
    val position = remember { Animatable(0f) }
    LaunchedEffect(attempt, filtered) {
        winner = null
        if (filtered.isEmpty()) {
            ring = emptyList()
            return@LaunchedEffect
        }
        val eligible = filtered.filter { it.id !in recent }.ifEmpty { filtered.filter { it.id != recent.firstOrNull() } }
        val chosen = eligible.ifEmpty { filtered }.random()
        val others = filtered.filter { it.id != chosen.id }.shuffled()
        if (!calm && others.isNotEmpty()) {
            val sequence = listOf(chosen) + others.take(8)
            images = coroutineScope {
                sequence.map { book ->
                    async { book.id to model.catalog.artwork(book.cover, book.title, model, 360) }
                }.awaitAll().toMap()
            }
            // Another cover starts in front, then the ring makes two full turns and stops at the chosen one.
            position.snapTo((sequence.size / 2).toFloat())
            ring = sequence
            var lastIndex = 0
            var lastTick = 0L
            position.animateTo(sequence.size * 3f, tween(2000, easing = CubicBezierEasing(.15f, .6f, .25f, 1f))) {
                val index = value.roundToInt()
                val now = SystemClock.uptimeMillis()
                if (index != lastIndex && now - lastTick >= 55) {
                    if (model.theme.prefs.haptics) haptics.performHapticFeedback(HapticFeedbackType.SegmentFrequentTick)
                    lastTick = now
                }
                lastIndex = index
            }
        } else {
            position.snapTo(0f)
            images = emptyMap()
            ring = listOf(chosen)
        }
        onWinner((listOf(chosen.id) + recent).take(10))
        winner = chosen
    }
    Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(bottom = 24.dp),
        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(14.dp)) {
        Text("Random", style = Theme.shelfHeading)
        if (genres.isNotEmpty()) Chips(listOf("All genres") + genres, genres.indexOf(selectedGenre) + 1,
            { genre = genres.getOrNull(it - 1) })
        if (filtered.isEmpty()) {
            Secondary("No matching titles.")
            return@Column
        }
        val accent = LocalAccent.current
        me.febsho.aiobooks.feature.home.TurningRing(ring.size, 176.dp, position, Modifier.clearAndSetSemantics { }) { index ->
            val book = ring[index]
            val landed = index == 0 && winner != null && !calm
            val frame = Modifier.width(if (book.kind == BookKind.audio) 176.dp else 118.dp)
                .shadow(if (landed) 18.dp else 8.dp, RoundedCornerShape(10.dp),
                    ambientColor = if (landed) accent else Color.Black, spotColor = if (landed) accent else Color.Black)
            if (ring.size == 1) model.Cover(book.cover, book.title, book.author, book.kind, frame, pixelLimit = 360)
            else CoverView(book.title, book.author, book.kind.rawValue, images[book.id], frame)
        }
        val selected = winner
        if (selected == null) Secondary("Shuffling …")
        else {
            Text(model.catalogTitle(selected), Modifier.fillMaxWidth().padding(horizontal = 20.dp), style = Theme.shelfHeading,
                textAlign = androidx.compose.ui.text.style.TextAlign.Center)
            Secondary(selected.author, Modifier.padding(horizontal = 20.dp))
            if (model.owned(selected) != null) Secondary("In your library")
        }
        Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(8.dp, Alignment.CenterHorizontally), Alignment.CenterVertically) {
            GlassButton({ winner = null; attempt++ }, enabled = winner != null && filtered.size > 1) { Text("Shuffle again") }
            GlassButton({ winner?.let(detail) }, prominent = true, enabled = winner != null) { Text("View details") }
        }
        Row(Modifier.fillMaxWidth().heightIn(min = 48.dp), Arrangement.spacedBy(8.dp, Alignment.CenterHorizontally),
            Alignment.CenterVertically) {
            if (selected != null && model.saved.state != null) {
                WishlistButton(model, selected)
                GlassButton({ model.saved.hide(selected) }) { Text("Not interested") }
            }
        }
    }
}

/** Publisher, curated, community and genre stacks above the plain shelves. */
@Composable
fun CuratedDecks(model: AppModel, kind: BookKind, groups: List<CatalogGroup>) {
    val books = groups.flatMap { it.items }.distinctBy { it.id }
    var picks by remember(kind) { mutableStateOf<List<Recommendation>>(emptyList()) }
    var open by remember(kind) { mutableStateOf<Deck?>(null) }
    var ready by remember(kind) { mutableStateOf(false) }
    var saving by remember(kind) { mutableStateOf(false) }
    var failure by remember(kind) { mutableStateOf<String?>(null) }
    var attempt by remember(kind) { mutableIntStateOf(0) }
    LaunchedEffect(kind, attempt, model.offline) {
        failure = null
        if (model.offline) {
            failure = "Recommendations are available online."
            return@LaunchedEffect
        }
        try {
            val result = kotlinx.coroutines.withTimeoutOrNull(30_000) { model.client.recommendations(kind) }
            if (result == null) failure = "Recommendations took too long to load."
            else { picks = result.picks; ready = true }
        } catch (e: CancellationException) { throw e }
        catch (e: Exception) { model.expired(e); failure = errorMessage(e) }
    }
    val houses = if (kind == BookKind.comic) groups.filter { it.title in publishers } else emptyList()
    fun list(title: String, description: String, list: List<Book>) = Deck(title, list, "${titles(list.size)}  ↗", description)
    val current = Year.now().value
    val curated = buildList {
        add(list("Fresh off the Press", "New arrivals from the last two years.", books.filter { year(it) in current - 1..current }))
        add(list("Across the Decades", "Older favorites, starting with the earliest releases.",
            books.filter { year(it) in 1 until current - 20 }.sortedBy(::year)))
        add(list("The Shortlist", "Highest scores among titles with at least ten ratings.",
            books.filter { (it.rating?.count ?: 0) >= 10 }.sortedByDescending { it.rating?.average ?: 0.0 }.take(30)))
        groups.filter { it !in houses }.take(8).forEach { group ->
            if (group.title == "Most Popular · Apple Books")
                add(0, list(group.title, "A mix of bestsellers from the US, UK, Germany and France.", group.items))
            else add(list(group.title, if (group.title.startsWith("Top 10")) "Follow the latest shifts in your catalog."
                else "Explore the full selection.", group.items))
        }
    }.filter { it.books.isNotEmpty() }.distinctBy { it.title }
    val community = prompts.map { (prompt, title, description) ->
        val count = picks.filter { pick -> pick.prompt == prompt.rawValue && books.any { it.id == pick.id } }.sumOf { it.count }
        Deck(title, books, if (count > 0) "$count ${if (count == 1) "vote" else "votes"} · View picks ↗" else "Add your pick ↗",
            description, prompt = prompt)
    }
    val categories = genres.mapNotNull { genre ->
        val match = Regex(genre.pattern, RegexOption.IGNORE_CASE)
        val found = groups.filter { match.containsMatchIn(it.title) }.flatMap { it.items }.distinctBy { it.id }
        if (found.isEmpty()) null else Deck(genre.name, found, titles(found.size), icon = genre.icon, color = Color(genre.color))
    }
    fun browse(deck: Deck) {
        if (deck.prompt != null) {
            open = deck
            return
        }
        val rows = deck.books.mapIndexed { index, book ->
            val row = model.catalogRow(book)
            if (deck.title.startsWith("Top 10")) row.copy(title = "${index + 1}. ${row.title}") else row
        }
        model.router.push(Route.Page(deck.title) { padding ->
            ShelfGrid(model, rows, padding, "discovery/${deck.title}", header = {
                if (deck.description.isNotBlank()) Secondary(deck.description)
            })
        })
    }
    Column(verticalArrangement = Arrangement.spacedBy(24.dp)) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp), verticalAlignment = Alignment.CenterVertically) {
            ShelfHeading(kind.label(), {
                model.router.push(Route.Page(kind.label()) { padding ->
                    ShelfGrid(model, books.map { model.catalogRow(it) }, padding, "discovery/${kind.rawValue}")
                })
            })
        }
        Rail(model, "Browse by Publisher", houses.map { Deck(it.title, it.items, "${it.items.size} comics ↗") }, ::browse)
        Rail(model, "Curated Lists", curated, ::browse)
        if (books.isNotEmpty()) Rail(model, "Community Prompts", community, ::browse)
        Rail(model, "Browse by Genre", categories, ::browse)
    }
    open?.let { deck ->
        var filter by remember(deck.title) { mutableStateOf("") }
        var sort by remember(deck.title) { mutableStateOf("catalog") }
        BookSheet({ open = null }) {
            val prompt = deck.prompt
            val visible = deck.books.filter(model.saved::visible)
            val ranked = if (prompt == null) visible else visible.sortedByDescending { book ->
                picks.firstOrNull { it.prompt == prompt.rawValue && it.id == book.id }?.count ?: 0
            }
            val term = filter.trim().lowercase()
            val found = ranked.filter {
                term.isEmpty() || (listOf(it.title, it.author) + it.aliases).joinToString(" ").lowercase().contains(term)
            }.let { list ->
                when (sort) {
                    "title" -> list.sortedWith(compareBy(java.text.Collator.getInstance(java.util.Locale.ENGLISH)) { it.title })
                    "newest" -> list.sortedByDescending(::year)
                    else -> list
                }
            }
            LazyVerticalGrid(GridCells.Adaptive(when (model.theme.prefs.covers) {
                "small" -> 88.dp
                "large" -> 140.dp
                else -> 104.dp
            }), Modifier.fillMaxHeight().padding(horizontal = 16.dp),
                horizontalArrangement = Arrangement.spacedBy(14.dp), verticalArrangement = Arrangement.spacedBy(16.dp),
                contentPadding = PaddingValues(bottom = 32.dp)) {
                item(span = { GridItemSpan(maxLineSpan) }) {
                    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                        Heading(deck.title)
                        SearchField(filter, { filter = it }, "Filter by title or author …", Modifier.fillMaxWidth())
                        MenuPicker("Sort by", sort, listOf("catalog" to "Catalog order", "title" to "Title A–Z",
                            "newest" to "Newest first")) { sort = it }
                        Secondary(titles(found.size))
                        if (prompt != null) {
                            val error = failure
                            when {
                                error != null -> {
                                    Secondary(error)
                                    if (!ready) GlassButton({ attempt++ }) { Text("Retry") }
                                }
                                !ready -> LoadingView("Loading recommendations …")
                                else -> Secondary("One pick per question. Tap your pick again to remove it. Only totals are shared.")
                            }
                        }
                    }
                }
                if (found.isEmpty()) item(span = { GridItemSpan(maxLineSpan) }) {
                    EmptyView("No matching titles.", Icons.Default.Search)
                }
                gridItems(found, key = { it.id }) { book ->
                    val source = "discovery/collection/${book.id}"
                    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        val rank = if (deck.title.startsWith("Top 10")) deck.books.indexOf(book) + 1 else 0
                        val row = model.catalogRow(book)
                        model.ShelfTile(row.copy(title = if (rank > 0) "$rank. ${row.title}" else row.title), source,
                            beforeOpen = { open = null })
                        if (prompt != null) {
                            val vote = picks.firstOrNull { it.prompt == prompt.rawValue && it.id == book.id }
                            val mine = vote?.mine == true
                            GlassButton({
                                saving = true
                                model.scope.launch {
                                    try { picks = model.client.recommendations(kind, prompt, book.id.takeUnless { mine }).picks }
                                    catch (e: CancellationException) { throw e }
                                    catch (e: Exception) { model.report(e) }
                                    finally { saving = false }
                                }
                            }, enabled = ready && !saving, padding = PaddingValues(horizontal = 10.dp, vertical = 6.dp)) {
                                Text((if (mine) "✓ Your pick" else "Recommend") + (vote?.let { " · ${it.count}" } ?: ""),
                                    style = Theme.caption)
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun Rail(model: AppModel, title: String, decks: List<Deck>, open: (Deck) -> Unit) {
    if (decks.isEmpty()) return
    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
        ShelfHeading(title, {
            val books = decks.flatMap { it.books }.distinctBy { it.id }
            model.router.push(Route.Page(title) { ShelfGrid(model, books.map { model.catalogRow(it) }, it, "discovery/$title") })
        }, Modifier.padding(horizontal = 16.dp))
        LazyRow(contentPadding = PaddingValues(horizontal = 16.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            items(decks, key = { it.title }) { deck ->
                Column(Modifier.width(LocalBookWindow.current.coverSize(196.dp)).clip(RoundedCornerShape(16.dp))
                    .background(deck.color?.copy(alpha = .13f) ?: Color.White.copy(alpha = .06f))
                    .clickable { open(deck) }.padding(13.dp), verticalArrangement = Arrangement.spacedBy(7.dp)) {
                    if (deck.icon != null) Icon(deck.icon, null, tint = deck.color ?: Color.White)
                    else Box(Modifier.fillMaxWidth().height(107.dp), contentAlignment = Alignment.Center) {
                        // The stack fans open with a spring the first time it scrolls into view.
                        var opened by remember { mutableStateOf(false) }
                        LaunchedEffect(Unit) { opened = true }
                        val calm = LocalReducedMotion.current
                        val fan by animateFloatAsState(if (opened || calm) 1f else 0f, spring(.76f, 90f), label = "fan")
                        deck.books.take(3).withIndex().reversed().forEach { (i, book) ->
                            val side = if (i == 1) -1 else 1
                            model.Cover(book.cover, book.title, book.author, book.kind,
                                Modifier.offset(x = if (i == 0) 0.dp else 29.dp * side * fan).rotate(if (i == 0) 0f else 11f * side * fan)
                                    .width(if (book.kind == BookKind.audio) 83.dp else 63.dp), "discovery/$title/${deck.title}/$i")
                        }
                    }
                    Text(deck.title, style = Theme.bookCaption, maxLines = 2)
                    if (deck.description.isNotEmpty()) Secondary(deck.description, lines = 2)
                    Secondary(deck.tally)
                }
            }
        }
    }
}
