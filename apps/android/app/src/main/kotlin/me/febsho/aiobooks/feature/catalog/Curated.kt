package me.febsho.aiobooks.feature.catalog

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

/** The charts that say what is popular right now, best source first. */
fun popular(groups: List<CatalogGroup>): List<Book> =
    listOf("Across the Charts", "Trending", "Voices Around the World", "Top 10", "Popular").firstNotNullOfOrNull { name ->
        groups.firstOrNull { it.title.startsWith(name) && it.items.isNotEmpty() }?.items
    } ?: groups.firstOrNull()?.items.orEmpty()

/** Publisher, curated, community and genre stacks above the plain shelves. */
@Composable
fun CuratedDecks(model: AppModel, kind: BookKind, groups: List<CatalogGroup>, spotlight: @Composable () -> Unit = {}) {
    val books = groups.flatMap { it.items }.distinctBy { it.id }
    var picks by remember(kind) { mutableStateOf<List<Recommendation>>(emptyList()) }
    var open by remember(kind) { mutableStateOf<Deck?>(null) }
    var ready by remember(kind) { mutableStateOf(false) }
    var saving by remember(kind) { mutableStateOf(false) }
    var failure by remember(kind) { mutableStateOf<String?>(null) }
    var attempt by remember(kind) { mutableIntStateOf(0) }
    LaunchedEffect(kind, attempt) {
        failure = null
        try { picks = model.client.recommendations(kind).picks; ready = true }
        catch (e: CancellationException) { throw e }
        catch (e: Exception) { if (!model.expired(e)) failure = errorMessage(e) }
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
            if (group.title == "Across the Charts · Apple Books")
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
    Column(verticalArrangement = Arrangement.spacedBy(24.dp)) {
        GlassButton({ open = Deck(kind.label(), books, "") }, Modifier.padding(horizontal = 16.dp)) { Text("All ${titles(books.size)} ↗") }
        spotlight()
        Rail(model, "Browse by Publisher", houses.map { Deck(it.title, it.items, "${it.items.size} comics ↗") }) { open = it }
        Rail(model, "Curated Lists", curated) { open = it }
        if (books.isNotEmpty()) Rail(model, "Community Prompts", community) { open = it }
        Rail(model, "Browse by Genre", categories) { open = it }
    }
    open?.let { deck ->
        var filter by remember(deck.title) { mutableStateOf("") }
        var sort by remember(deck.title) { mutableStateOf("catalog") }
        BookSheet({ open = null }) {
            val prompt = deck.prompt
            val ranked = if (prompt == null) deck.books else deck.books.sortedByDescending { book ->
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
            LazyVerticalGrid(GridCells.Adaptive(104.dp), Modifier.fillMaxHeight().padding(horizontal = 16.dp),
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
                        model.Tile(if (rank > 0) "$rank. ${book.title}" else book.title, book.author, book.cover,
                            book.kind, source, Modifier.fillMaxWidth()) { open = null; model.router.detail(book, source) }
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
        Heading(title, Modifier.padding(horizontal = 16.dp))
        LazyRow(contentPadding = PaddingValues(horizontal = 16.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            items(decks, key = { it.title }) { deck ->
                Column(Modifier.width(196.dp).clip(RoundedCornerShape(16.dp))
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
