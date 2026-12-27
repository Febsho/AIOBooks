package me.febsho.aiobooks.feature.home

import me.febsho.aiobooks.feature.extras.AchievementsCard
import me.febsho.aiobooks.feature.extras.countingUp
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.scale
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.sp
import java.time.LocalDate
import java.util.Locale
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.saveable.listSaver
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import java.time.LocalTime
import java.time.format.DateTimeFormatter
import kotlinx.coroutines.launch
import me.febsho.aiobooks.core.*
import me.febsho.aiobooks.feature.catalog.WishlistShelf
import me.febsho.aiobooks.feature.catalog.YearGoal
import me.febsho.aiobooks.feature.library.CollectionsShelf
import me.febsho.aiobooks.feature.settings.DownloadsManager
import me.febsho.aiobooks.design.*
import me.febsho.aiobooks.kit.*
import me.febsho.aiobooks.shell.*


private val readColor = Color(0xff40c8e0)
private val listenColor = Color(0xff5e5ce6)

private fun rounded(number: Double) = Math.floor(number + .5).toLong().toString()

private fun time(seconds: Double): String {
    val value = if (seconds.isFinite()) maxOf(0.0, seconds) else 0.0
    val minutes = Math.floor(value / 60)
    return when {
        minutes >= 60 -> "${rounded(Math.floor(minutes / 60))}h ${rounded(minutes % 60)}m"
        minutes >= 1 -> "${rounded(minutes)} min"
        else -> "${rounded(Math.floor(value))} sec"
    }
}

private fun date(value: LocalDate, pattern: String) = value.format(DateTimeFormatter.ofPattern(pattern, Locale.US))

private fun change(current: Double, previous: Double): String {
    val percent = ActivityHistory.periodChangePercent(current, previous)
        ?: return if (current > 0) "New this period" else "No activity yet"
    val direction = if (percent > 0) "▲ ${rounded(percent)}%" else if (percent < 0) "▼ ${rounded(-percent)}%" else "Same"
    return "$direction vs previous period"
}

@Composable
private fun Card(title: String, content: @Composable ColumnScope.() -> Unit) =
    GlassSurface(Modifier.fillMaxWidth(), shape = RoundedCornerShape(26.dp)) {
        Column(Modifier.fillMaxWidth().padding(18.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Text(title, style = Theme.shelfHeading)
            content()
        }
    }

@Composable
fun OverviewView(model: AppModel, insets: PaddingValues) {
    val greeting = when (LocalTime.now().hour) {
        in 0..4 -> "Good night"
        in 5..11 -> "Good morning"
        in 12..17 -> "Good afternoon"
        else -> "Good evening"
    }
    val layout = overviewLayout(model)
    val available = model.library.filter { !model.offline || model.local(it.id) != null }
    val lastActivity = available.mapNotNull { item ->
        model.positions[item.id]?.takeUnless { it.reset == true || model.saved.isSetAside(item) }
            ?.let { model.works.key(item) to it.at }
    }.groupBy({ it.first }, { it.second }).mapValues { (_, times) -> times.max() }
    val continuing = model.works.collapse(available).filter { model.works.key(it) in lastActivity }
        .sortedByDescending { lastActivity[model.works.key(it)] }
    val recent = continuing.take(8)
    val ringVisible = "continue" !in layout.hidden && recent.isNotEmpty()
    val position = rememberSaveable(recent.map { it.id }, saver = listSaver(
        save = { listOf(it.value) }, restore = { Animatable(it.first() as Float) },
    )) { Animatable(0f) }
    val index by remember(position, recent.size) {
        derivedStateOf { if (recent.isEmpty()) 0 else ringFront(position.value, recent.size) }
    }
    SideEffect {
        if (model.router.tab == AppTab.overview && model.router.top.route == null) {
            model.overviewCover = recent.getOrNull(index)?.cover?.takeIf { ringVisible }
        }
    }
    val report = model.activityReport(ActivityHistory.Range.week)
    val today = report.days.lastOrNull()?.totals?.seconds ?: 0.0
    Page(insets, horizontal = 0, maxWidth = GalleryWidth, overview = true) {
        item {
            Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp), verticalAlignment = Alignment.CenterVertically) {
                Text("$greeting, ${model.username}", Modifier.weight(1f), fontSize = 22.sp,
                    fontWeight = FontWeight.Bold, maxLines = 2)
            }
        }
        for (section in layout.order.filterNot { it in layout.hidden }) when (section) {
        "continue" -> {
        if (recent.isNotEmpty()) item("hero") {
            ShelfHeading("Continue", {
                model.router.push(Route.Page("Continue") { ShelfGrid(model, continuing.map(::libraryRow), it, "overview/continue", true) })
            }, Modifier.padding(horizontal = 16.dp))
            val item = recent[index]
            val source = "overview/hero/${item.id}"
            Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(12.dp)) {
                CoverRing(model, recent, position) { book, from -> model.open(book, from) }
                if (recent.size > 1) Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    recent.indices.forEach { i ->
                        val width by animateDpAsState(if (i == index) 22.dp else 7.dp, Motion.snappy(), label = "dot")
                        Box(Modifier.size(width, 7.dp).clip(CircleShape)
                            .background(Color.White.copy(alpha = if (i == index) .95f else .25f)))
                    }
                }
                Column(Modifier.padding(horizontal = 16.dp), horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Text(item.title, fontSize = 22.sp, fontWeight = FontWeight.Bold, textAlign = TextAlign.Center, maxLines = 1,
                        overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis)
                    val done = (model.positions[item.id]?.done ?: 0.0).coerceIn(0.0, 1.0)
                    Secondary("${item.author.ifEmpty { "Unknown author" }}  •  ${rounded(done * 100)}% complete")
                }
                GlassButton({ model.open(item, source) }, Modifier.adaptiveWidth(320.dp).padding(horizontal = 16.dp).fillMaxWidth(),
                    prominent = true) {
                    Icon(if (item.kind == BookKind.audio) Icons.Default.PlayArrow else Icons.Default.MenuBook, null)
                    Text(if (item.kind == BookKind.audio) "Continue listening" else "Continue reading")
                }
            }
        }
        if (recent.isEmpty()) item("empty-hero") {
            if (model.library.isEmpty() && model.loadingLibrary) ShelfLoading()
            else Box(Modifier.padding(horizontal = 16.dp).fillMaxWidth().heightIn(min = 96.dp)
                .clip(RoundedCornerShape(24.dp)).background(LocalAccent.current.copy(alpha = .16f))
                .clickable { if (model.library.isEmpty()) model.router.select(AppTab.discovery) else model.router.showLibrary() }
                .padding(16.dp), contentAlignment = Alignment.Center) {
                Text(if (model.library.isEmpty()) "Find your first title in Discovery →" else "Explore your library →",
                    style = Theme.shelfHeading, textAlign = TextAlign.Center)
            }
        }
        }
        "stats" -> item("tiles") {
            val accent = LocalAccent.current
            val dim = Color.White.copy(alpha = .16f)
            val most = maxOf(report.days.maxOfOrNull { it.totals.seconds } ?: 0.0, 1.0)
            Row(Modifier.padding(horizontal = 16.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                @Composable
                fun RowScope.tile(value: String, label: String, action: () -> Unit, graphic: @Composable () -> Unit) {
                    GlassSurface(Modifier.weight(1f).clip(RoundedCornerShape(20.dp)).clickable(onClick = action),
                        RoundedCornerShape(20.dp)) {
                        Column(Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                            Box(Modifier.height(32.dp), contentAlignment = Alignment.CenterStart) { graphic() }
                            Text(value, fontSize = 20.sp, fontWeight = FontWeight.Bold, maxLines = 1)
                            Text(label, style = Theme.caption, color = Theme.secondary, maxLines = 1)
                        }
                    }
                }
                tile("${report.streak.current}", "day streak", { model.router.select(AppTab.statistics) }) {
                    Row(horizontalArrangement = Arrangement.spacedBy(3.dp)) {
                        report.days.forEach {
                            Box(Modifier.size(7.dp).clip(CircleShape).background(if (it.totals.seconds > 0) accent else dim))
                        }
                    }
                }
                tile(time(report.totals.seconds), "this week", { model.router.select(AppTab.statistics) }) {
                    Row(Modifier.height(32.dp), verticalAlignment = Alignment.Bottom,
                        horizontalArrangement = Arrangement.spacedBy(3.dp)) {
                        report.days.forEach {
                            Box(Modifier.width(7.dp).height((5 + 25 * it.totals.seconds / most).dp).clip(CircleShape)
                                .background(Color.White.copy(alpha = .35f)))
                        }
                    }
                }
                tile(time(today), "of ${model.goal} min today", { model.router.select(AppTab.statistics) }) {
                    androidx.compose.material3.CircularProgressIndicator(
                        { ActivityHistory.goalFraction(today, model.goal).toFloat() }, Modifier.size(28.dp),
                        color = accent, strokeWidth = 5.dp, trackColor = dim, gapSize = 0.dp)
                }
            }
        }
        "goal" -> item("yearly-goal") {
            Box(Modifier.padding(horizontal = 16.dp)) {
                YearGoal(model, showProgress = true)
            }
        }
        "recent" -> {
        val items = model.works.collapse(available).sortedWith(compareByDescending<LibraryItem> {
            model.works.versions(it).maxOfOrNull { version -> epochMillis(version.added) } ?: 0L
        }.thenBy { it.id })
        if (items.isNotEmpty()) item("recent") { OverviewShelf(model, "Recently added", items) }
        }
        "wishlist" -> if (!model.saved.state?.wishlist.isNullOrEmpty()) item("wishlist") { WishlistShelf(model) }
        "next" -> {
            val own = model.mangaFolders.filter { it.titles }
            val candidates = model.works.collapse(model.library.filter { !model.saved.isFinished(it) && (!model.offline || model.local(it.id) != null) })
            val byID = model.library.associateBy { it.id }
            val next = (continuing + model.workLibrary.filter(model.saved::isFinished)).mapNotNull { item ->
                // In a folder of the reader's own the order of the folder counts.
                val folder = own.firstOrNull { item.id in it.chapters }
                if (folder == null) nextInSeries(item, candidates)
                else folder.chapters.drop(folder.chapters.indexOf(item.id) + 1).mapNotNull(byID::get)
                    .firstOrNull { !model.saved.isFinished(it) }
            }
                .filter { !model.saved.isFinished(it) && (!model.offline || model.local(it.id) != null) }.distinctBy { it.id }
            // A later chapter does not count while the one in between is still missing.
            val owned = next.filter { item ->
                val number = item.chapter?.number?.toDoubleOrNull() ?: return@filter true
                continuing.none { it.chapter?.id == item.chapter?.id &&
                    number >= (it.chapter?.number?.toDoubleOrNull()?.toInt() ?: Int.MAX_VALUE - 2) + 2 }
            }
            if (owned.isNotEmpty()) item("next") { OverviewShelf(model, "Next up", owned) }
            item("upcoming") { UpcomingShelf(model, continuing, owned.isEmpty()) }
        }
        "downloads" -> item("downloads") {
            Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp), verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.weight(1f)) {
                    ShelfHeading("Downloads", {
                        model.router.push(Route.Page("Downloads") { padding ->
                            val rows = model.titles.values.filter { it.complete }.sortedByDescending { it.downloadedAt }.map { it.item }
                            ShelfGrid(model, model.works.collapse(rows).map(::libraryRow), padding, "overview/downloads", libraryBacked = true, downloadedOnly = true)
                        })
                    })
                    Secondary("${model.titles.values.count { it.complete }} available offline")
                }
                GlassButton({ model.router.push(Route.Page("Downloads manager") { DownloadsManager(model, it) }) }) { Text("Manage") }
            }
            val downloaded = model.works.collapse(model.titles.values.filter { it.complete }.sortedByDescending { it.downloadedAt }.map { it.item })
            if (downloaded.isNotEmpty()) OverviewShelf(model, null, downloaded)
        }
        "collections" -> item("collections") { CollectionsShelf(model, Modifier.padding(horizontal = 16.dp)) }
        "finished" -> {
            val finished = model.works.collapse(available).filter(model.saved::isFinished).sortedByDescending { model.positions[it.id]?.at ?: 0 }
            if (finished.isNotEmpty()) item("finished") { OverviewShelf(model, "Finished", finished) }
        }
        "library" -> item("library") {
            Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp), verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.weight(1f)) {
                    ShelfHeading("My Library", { model.router.showLibrary() })
                    Secondary("${model.workLibrary.size} titles")
                }
                GlassButton({ model.router.showLibrary() }) { Text("Open") }
            }
        }
        }
    }
    if (model.editingOverview) OverviewEditor(model, { model.editingOverview = false })
}

private val homeLabels = mapOf("continue" to "Continue", "stats" to "Statistics", "goal" to "Yearly goal",
    "recent" to "Recently added", "next" to "Next up", "downloads" to "Downloads", "collections" to "Collections",
    "wishlist" to "Wishlist", "finished" to "Finished this year", "library" to "My Library")

private fun overviewLayout(model: AppModel): HomeLayout {
    val defaults = model.theme.prefs
    return (model.preferences.value<HomeLayout>("home") ?: HomeLayout(hidden = buildList {
        if (!defaults.homeStats) add("stats")
        if (!defaults.homeGoal) add("goal")
        if (!defaults.homeRecent) add("recent")
        if (!defaults.homeWishlist) add("wishlist")
    })).normalized()
}

@Composable
internal fun OverviewEditor(model: AppModel, close: () -> Unit) {
    var layout by remember { mutableStateOf(overviewLayout(model)) }
    BookSheet(close) {
        Row(Modifier.fillMaxWidth().padding(16.dp), verticalAlignment = Alignment.CenterVertically) {
            Heading("Customize Overview", Modifier.weight(1f))
            GlassButton({ model.preferences.put("home", layout); close() }, prominent = true) { Text("Done") }
        }
        LazyColumn {
            items(layout.order, key = { it }) { id ->
                val index = layout.order.indexOf(id)
                fun move(offset: Int) {
                    val order = layout.order.toMutableList()
                    order.removeAt(index)
                    order.add(index + offset, id)
                    layout = layout.copy(order = order)
                }
                FormRow(homeLabels[id].orEmpty(), chevron = false) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        GlassIconButton(Icons.Default.KeyboardArrowUp, "Move ${homeLabels[id]} up", { move(-1) }, enabled = index > 0)
                        GlassIconButton(Icons.Default.KeyboardArrowDown, "Move ${homeLabels[id]} down", { move(1) },
                            enabled = index < layout.order.lastIndex)
                        IOSSwitch(id !in layout.hidden, { visible ->
                            layout = layout.copy(hidden = if (visible) layout.hidden - id else layout.hidden + id)
                        })
                    }
                }
            }
        }
    }
}

@Composable
private fun OverviewShelf(model: AppModel, heading: String?, books: List<LibraryItem>) {
    val rows = books.map(::libraryRow)
    if (heading == null) model.BookRailTiles(rows.take(8), "overview/downloads")
    else model.BookRail(heading, rows, "overview", preview = 12, libraryBacked = true)
}

/** Stacked reading and listening columns; tapping one shows its numbers underneath. */
@Composable
private fun Chart(columns: List<Triple<String, Pair<Double, Double>, String>>, stacked: Boolean) {
    var picked by remember(columns.size) { mutableStateOf<Int?>(null) }
    var shown by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) { shown = true }
    val grow by animateFloatAsState(if (shown || LocalReducedMotion.current) 1f else 0f, Motion.spring(.8f, .15f), label = "bars")
    val max = maxOf(columns.maxOfOrNull { it.second.first + it.second.second } ?: 0.0, 1.0)
    Canvas(Modifier.fillMaxWidth().height(156.dp).pointerInput(columns.size) {
        detectTapGestures { point ->
            val index = (point.x / (size.width.toFloat() / columns.size)).toInt().coerceIn(0, columns.lastIndex)
            picked = if (picked == index) null else index
        }
    }) {
        val step = size.width / columns.size.coerceAtLeast(1)
        val width = step * .62f
        columns.forEachIndexed { i, column ->
            val (reading, listening) = column.second
            val alpha = if (picked == null || picked == i) 1f else .35f
            val x = i * step + (step - width) / 2
            val corner = CornerRadius(minOf(width / 2, 6.dp.toPx()))
            val total = ((reading + listening) / max).toFloat() * size.height * grow
            drawRoundRect(listenColor.copy(alpha = alpha),
                Offset(x, size.height - total.coerceAtLeast(2f)), Size(width, total.coerceAtLeast(2f)), corner)
            if (stacked && reading > 0) {
                val top = (reading / max).toFloat() * size.height * grow
                drawRoundRect(readColor.copy(alpha = alpha), Offset(x, size.height - total), Size(width, top), corner)
            }
        }
    }
    Row(Modifier.fillMaxWidth()) {
        columns.filter { it.first.isNotEmpty() }.let { labels ->
            labels.forEach { Text(it.first, Modifier.weight(1f), style = Theme.caption, color = Theme.secondary, maxLines = 1,
                textAlign = TextAlign.Center) }
        }
    }
    picked?.let { columns.getOrNull(it) }?.let { Secondary(it.third) }
}

@Composable
private fun Tile(name: String, value: String, note: String?, modifier: Modifier) {
    Column(modifier.clip(RoundedCornerShape(16.dp)).background(Color.White.copy(alpha = .045f)).padding(14.dp),
        verticalArrangement = Arrangement.spacedBy(5.dp)) {
        Text(name, fontSize = 14.sp, color = Theme.secondary)
        Text(countingUp(value), fontSize = 22.sp, fontWeight = FontWeight.SemiBold)
        if (note != null) Text(note, fontSize = 13.sp, color = Theme.secondary)
    }
}

@Composable
private fun Meter(title: String, value: Double, maximum: Double, note: String, modifier: Modifier = Modifier) {
    Column(modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            Text(title, Modifier.weight(1f), fontWeight = FontWeight.Bold, fontSize = 14.sp, maxLines = 2)
            Text(note, color = Theme.secondary, fontSize = 14.sp)
        }
        val fraction = if (maximum > 0) (value / maximum).toFloat().coerceIn(0f, 1f) else 0f
        Box(Modifier.fillMaxWidth().height(4.dp).clip(CircleShape).background(Color.White.copy(alpha = .1f))) {
            Box(Modifier.fillMaxHeight().fillMaxWidth(fraction).background(readColor))
        }
    }
}

@Composable
private fun Heatmap(days: List<ActivityHistory.HeatDay>) {
    var picked by remember { mutableStateOf<ActivityHistory.HeatDay?>(null) }
    fun color(level: Int) = if (level == 0) Color.White.copy(alpha = .08f) else readColor.copy(alpha = level * .22f + .1f)
    Card("Last 52 weeks") {
        val scroll = rememberScrollState()
        LaunchedEffect(scroll.maxValue) { scroll.scrollTo(scroll.maxValue) }
        Row(Modifier.horizontalScroll(scroll), horizontalArrangement = Arrangement.spacedBy(3.dp)) {
            days.chunked(7).forEachIndexed { index, week ->
                Column(verticalArrangement = Arrangement.spacedBy(3.dp)) {
                    val first = week.first().day.date
                    Box(Modifier.size(18.dp)) {
                        if (index == 0 || first.dayOfMonth <= 7) Text(date(first, "MMM"),
                            Modifier.wrapContentWidth(Alignment.Start, unbounded = true), fontSize = 10.sp,
                            color = Theme.secondary, maxLines = 1, softWrap = false)
                    }
                    week.forEach { cell ->
                        Box(Modifier.size(18.dp).clip(RoundedCornerShape(4.dp)).background(color(cell.level))
                            .clickable { picked = cell })
                    }
                }
            }
        }
        picked?.let { Secondary("${date(it.day.date, "MMM d")} · ${time(it.day.totals.seconds)} · ${it.day.rows.size} titles") }
        Row(horizontalArrangement = Arrangement.spacedBy(5.dp), verticalAlignment = Alignment.CenterVertically) {
            Secondary("Less")
            repeat(5) { Box(Modifier.size(12.dp).clip(RoundedCornerShape(3.dp)).background(color(it))) }
            Secondary("More")
        }
    }
}

@Composable
private fun Legend() {
    Row(horizontalArrangement = Arrangement.spacedBy(14.dp)) {
        listOf("Reading" to readColor, "Listening" to listenColor).forEach { (name, color) ->
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(5.dp)) {
                Box(Modifier.size(8.dp).clip(CircleShape).background(color))
                Text(name, style = Theme.caption, color = Theme.secondary)
            }
        }
    }
}

@Composable
fun StatisticsView(model: AppModel, insets: PaddingValues) {
    var range by remember { mutableIntStateOf(1) }
    var table by remember { mutableStateOf(false) }
    var yearly by remember { mutableStateOf(false) }
    val ranges = ActivityHistory.Range.entries
    /** The formats the numbers count, empty for all. */
    var kindCodes by remember { mutableStateOf(model.app.storage.getString("aio.statsKinds", "").orEmpty()) }
    val formatNames = listOf(BookKind.audio to "Audiobooks", BookKind.ebook to "Books", BookKind.comic to "Comics",
        BookKind.manga to "Manga")
    val kinds = kindCodes.split(',').filter { it.isNotEmpty() }.map(::BookKind).toSet()
    fun choose(next: Set<BookKind>) {
        kindCodes = if (next.size == formatNames.size) "" else next.joinToString(",") { it.rawValue }
        model.app.storage.edit().putString("aio.statsKinds", kindCodes).apply()
    }
    var removing by remember { mutableStateOf<ActivityHistory.TitleTotal?>(null) }
    var ratingsShown by remember { mutableIntStateOf(10) }
    val report = model.activityReport(ranges[range], kinds)
    val total = report.totals
    Page(insets, maxWidth = DetailWidth) {
        item { SegmentedControl(listOf("7 days", "30 days", "12 months", "All time"), range, { range = it }) }
        item("kinds") {
            Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                GlassButton({ choose(emptySet()) }, prominent = kinds.isEmpty()) { Text("All") }
                formatNames.forEach { (kind, name) ->
                    GlassButton({ choose(if (kind in kinds) kinds - kind else kinds + kind) }, prominent = kind in kinds) {
                        Text(name)
                    }
                }
            }
        }
        item("year-goal") { YearGoal(model, showProgress = true) }
        item("year-in-review") { FormRow("Year in review", icon = Icons.Default.AutoAwesome, onClick = { yearly = true }) }
        item("tiles") {
            val longest = report.longestDay
            val longestTime = longest?.totals?.seconds ?: 0.0
            fun share(value: Double) = if (total.seconds > 0) "${rounded(value / total.seconds * 100)}% of total" else null
            val tiles = listOf(
                Triple("Total time", time(total.seconds), report.previous?.let { change(total.seconds, it.seconds) } ?: "Since the beginning"),
                Triple("Reading", time(total.reading), share(total.reading)),
                Triple("Listening", time(total.listening), share(total.listening)),
                Triple("Pages viewed", "${total.pages}", if (total.activeDays > 0)
                    "${rounded(total.pages.toDouble() / total.activeDays)} per active day" else null),
                Triple("Titles opened", "${report.titlesOpened}", "${model.saved.finishedCount} finished overall"),
                Triple("Active days", "${total.activeDays}", "of ${report.days.size}"),
                Triple("Daily average", time(total.dailyAverage), "on active days"),
                Triple("Longest day", time(longestTime), if (longestTime > 0) longest?.let { date(it.date, "MMM d") } else null),
                Triple("Current streak", "${report.streak.current}", if (report.streak.current == 1) "day in a row" else "days in a row"),
                Triple("Best streak", "${report.streak.best}", if (report.streak.best == 1) "day" else "days"),
            )
            BoxWithConstraints {
                // As many columns as fit, so a tablet does not stretch two across.
                val columns = (maxWidth / 150.dp).toInt().coerceIn(2, 6)
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    tiles.chunked(columns).forEach { row ->
                        Row(Modifier.height(IntrinsicSize.Max), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                            row.forEach { Tile(it.first, it.second, it.third, Modifier.weight(1f).fillMaxHeight()) }
                            repeat(columns - row.size) { Spacer(Modifier.weight(1f)) }
                        }
                    }
                }
            }
        }
        item("achievements") { AchievementsCard(model, report.streak.current) }
        item("periods") {
            val unit = if (report.days.size <= 31) "day" else if (report.days.size <= 92) "week" else "month"
            val axis = if (unit == "month") "MMM" else "MMM d"
            val detail = if (unit == "month") "MMM yyyy" else "MMM d"
            val periods = report.periods
            val step = maxOf(1, (periods.size + 3) / 4)
            Card("Time per $unit") {
                Legend()
                Chart(periods.mapIndexed { index, period ->
                    Triple(if ((periods.size - 1 - index) % step == 0) date(period.start, axis) else "",
                        period.totals.reading to period.totals.listening,
                        "${date(period.start, detail)} · Reading ${time(period.totals.reading)} · Listening ${time(period.totals.listening)}")
                }, true)
                Row(Modifier.fillMaxWidth().clickable { table = !table }, verticalAlignment = Alignment.CenterVertically) {
                    Text("Show as table", Modifier.weight(1f), style = Theme.bookCaption, color = LocalAccent.current)
                    Icon(if (table) Icons.Default.ExpandLess else Icons.Default.ExpandMore, null, tint = LocalAccent.current)
                }
                if (table) Column {
                    @Composable
                    fun row(a: String, b: String, c: String, weight: FontWeight) {
                        Row(Modifier.padding(vertical = 7.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            listOf(a, b, c).forEach { Text(it, Modifier.weight(1f), fontSize = 14.sp, fontWeight = weight) }
                        }
                    }
                    row("Period", "Reading", "Listening", FontWeight.SemiBold)
                    periods.asReversed().forEach {
                        row(date(it.start, detail), time(it.totals.reading), time(it.totals.listening), FontWeight.Normal)
                    }
                }
            }
        }
        item("formats") {
            Card("By format") {
                val most = report.secondsByKind.values.maxOrNull() ?: 0.0
                listOf(BookKind.audio to "Audiobook", BookKind.ebook to "E-book", BookKind.comic to "Comic",
                    BookKind.manga to "Manga").forEach { (kind, name) ->
                    val seconds = report.secondsByKind[kind] ?: 0.0
                    Meter(name, seconds, most, "${time(seconds)} · ${report.libraryCountByKind[kind] ?: 0} in library")
                }
            }
        }
        item("weekdays") {
            Card("By weekday") {
                val names = listOf("Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday")
                Chart(names.zip(report.secondsByWeekday).map { (name, seconds) ->
                    Triple(name.take(1), seconds to 0.0, "$name · ${time(seconds)}")
                }, false)
            }
        }
        item("hours") {
            Card("Time of day") {
                if (report.secondsByHour.any { it > 0 }) Chart(report.secondsByHour.mapIndexed { hour, seconds ->
                    val label = String.format(Locale.US, "%02d", hour)
                    Triple(if (hour % 6 == 0) label else "", seconds to 0.0, "$label:00 · ${time(seconds)}")
                }, false)
                else Secondary("Collected from now on. Read or listen and the pattern appears here.")
            }
        }
        if (report.topTitles.isNotEmpty()) {
            item("titles") {
                Card("Top titles") {
                    val most = report.topTitles.first().seconds
                    report.topTitles.forEach { title ->
                        val note = time(title.seconds) + if (title.pages == 0) "" else " · ${title.pages} pages"
                        val item = model.library.find { it.id == title.id }
                        Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
                            val source = "statistics/top/${title.id}"
                            if (item == null) {
                                // The title left the library: the server keeps its cover for the statistics.
                                model.Cover("/stats/cover/${title.id}", title.title,
                                    model.account.statTitles[title.id]?.author.orEmpty(), title.kind, Modifier.width(38.dp),
                                    source, ratio = .70f)
                                Meter(title.title, title.seconds, most, note, Modifier.weight(1f))
                            } else Row(Modifier.weight(1f).clickable { model.open(item, source) },
                                horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
                                model.Cover(item.cover, item.title, item.author, item.kind, Modifier.width(38.dp), source, ratio = .70f)
                                val count = model.works.versions(item).size
                                Meter(title.title, title.seconds, most, if (count > 1) "$note · $count versions" else note, Modifier.weight(1f))
                            }
                            GlassIconButton(Icons.Default.Close, "Remove ${title.title} from statistics",
                                { removing = title }, Modifier.scale(.7f), enabled = !model.offline)
                        }
                    }
                }
            }
            item("authors") {
                Card("Top authors") {
                    if (report.topAuthors.isEmpty()) Secondary("No author information yet.")
                    report.topAuthors.forEach {
                        Meter(it.author, it.seconds, report.topAuthors.first().seconds, time(it.seconds))
                    }
                }
            }
        }
        item("heatmap") { Heatmap(report.heatmap) }
        val ratings = model.saved.state?.ratings.orEmpty().filter { kinds.isEmpty() || it.kind in kinds }.sortedByDescending { it.at }
        if (ratings.isNotEmpty()) item("ratings") {
            Card("Your ratings") {
                val average = String.format(Locale.US, "%.1f", ratings.map { it.stars }.average())
                Secondary("${ratings.size} rated · $average stars on average")
                ratings.take(ratingsShown).forEach { entry ->
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        Column(Modifier.weight(1f)) {
                            Text(entry.title, fontWeight = FontWeight.Bold, fontSize = 14.sp, maxLines = 2)
                            if (entry.author.isNotEmpty()) Secondary(entry.author)
                        }
                        Text("★".repeat(entry.stars.coerceIn(0, 5)) + "☆".repeat(5 - entry.stars.coerceIn(0, 5)),
                            color = Color(0xffffcc00))
                    }
                }
                if (ratings.size > ratingsShown) GlassButton({ ratingsShown += 20 }) { Text("Show more") }
            }
        }
        item {
            Secondary("Activity on all devices of this profile. Reading pauses after five idle minutes. Pages include repeat views.")
        }
    }
    if (yearly) YearReviewSheet(model) { yearly = false }
    removing?.let { title ->
        me.febsho.aiobooks.design.ConfirmationDialog("Remove from statistics?",
            "“${title.title}” disappears from statistics and history on all your devices.",
            listOf(me.febsho.aiobooks.design.BookAction("Remove", destructive = true) {
                removing = null
                model.scope.launch { model.account.removeActivity(title.id) }
            }), { removing = null })
    }
}

@Composable
fun HistoryView(model: AppModel, insets: PaddingValues) {
    val days = model.activity.history().filter { it.rows.isNotEmpty() }.sortedByDescending { it.date }
    Page(insets) {
        item { Text("All devices", style = Theme.bookCaption, color = Theme.secondary) }
        if (days.isEmpty()) item { EmptyView("Your reading and listening history will appear here.", Icons.Default.Schedule) }
        items(days, key = { it.date.toString() }) { day ->
            Column(verticalArrangement = Arrangement.spacedBy(9.dp)) {
                Text(date(day.date, "MMMM d, yyyy"), style = Theme.shelfHeading)
                day.rows.sortedWith(compareByDescending<ActivityHistory.Row> { it.entry.at }.thenBy { it.id }).forEach { row ->
                    val entry = row.entry
                    val item = model.library.find { it.id == row.id }
                    val clock = java.time.Instant.ofEpochMilli(entry.at.toLong()).atZone(java.time.ZoneId.systemDefault())
                        .format(DateTimeFormatter.ofPattern("h:mm a", Locale.US))
                    val detail = "$clock · ${time(entry.seconds)}" + if (entry.pages == 0) "" else " · ${entry.pages} pages"
                    if (item == null) Row(Modifier.fillMaxWidth().padding(10.dp),
                        horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
                        model.Cover("/stats/cover/${row.id}", entry.title, model.account.statTitles[row.id]?.author.orEmpty(),
                            entry.kind, Modifier.width(46.dp), "history/${day.date}/${row.id}")
                        Text("${entry.title} · $detail", fontSize = 14.sp)
                    }
                    else {
                        val source = "history/${day.date}/${item.id}"
                        Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(16.dp)).background(Color.White.copy(alpha = .045f))
                            .clickable { model.open(item, source) }.padding(10.dp),
                            horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
                            model.Cover(item.cover, item.title, item.author, item.kind, Modifier.width(46.dp), source)
                            Column {
                                Text(item.title, style = Theme.bookCaption, maxLines = 2)
                                Secondary(detail)
                            }
                        }
                    }
                }
            }
        }
    }
}
