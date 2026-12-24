package me.febsho.aiobooks.feature.settings

import me.febsho.aiobooks.BuildConfig
import android.content.Intent
import android.net.Uri
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import me.febsho.aiobooks.core.*
import me.febsho.aiobooks.design.*
import me.febsho.aiobooks.feature.catalog.MenuPicker
import me.febsho.aiobooks.feature.catalog.YearGoal
import me.febsho.aiobooks.feature.catalog.catalogLanguages
import me.febsho.aiobooks.feature.catalog.catalogKinds
import me.febsho.aiobooks.kit.*
import me.febsho.aiobooks.shell.*

@Composable
private fun PickerRow(title: String, value: String, options: List<Pair<String, String>>, hint: String? = null,
    divider: Boolean = true, select: (String) -> Unit) {
    var open by remember { mutableStateOf(false) }
    FormRow(title, subtitle = hint, chevron = false, divider = divider, onClick = { open = true }) {
        GlassMenu(open, { open = false }, options.map { (code, name) ->
            BookAction(name, checked = code == value) { select(code) }
        }) {
            Row(Modifier.clickable { open = true }, verticalAlignment = Alignment.CenterVertically) {
                Text(options.find { it.first == value }?.second ?: value, color = Theme.secondary)
                Icon(Icons.Default.UnfoldMore, null, Modifier.size(16.dp), tint = Theme.secondary)
            }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun Swatches(title: String, swatches: List<Triple<String, String, Color>>, value: String, select: (String) -> Unit) {
    Column(Modifier.padding(horizontal = 16.dp, vertical = 12.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Text(title)
        FlowRow(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp)) {
            swatches.forEach { (code, name, color) ->
                Column(Modifier.width(74.dp).clickable { select(code) }.padding(vertical = 3.dp),
                    horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(5.dp)) {
                    Box(Modifier.size(34.dp).then(if (value == code) Modifier.border(2.dp, Color.White, CircleShape) else Modifier),
                        contentAlignment = Alignment.Center) {
                        Box(Modifier.size(26.dp).clip(CircleShape).background(color)
                            .border(1.dp, Color.White.copy(alpha = .35f), CircleShape))
                    }
                    Text(name, fontSize = 14.sp, maxLines = 1)
                }
            }
        }
    }
}

@Composable
private fun ColourSheet(model: AppModel, start: Color, dismiss: () -> Unit) {
    val hsv = remember {
        FloatArray(3).also { android.graphics.Color.colorToHSV(start.toArgb(), it) }
    }
    var hue by remember { mutableFloatStateOf(hsv[0]) }
    var saturation by remember { mutableFloatStateOf(hsv[1]) }
    var value by remember { mutableFloatStateOf(hsv[2]) }
    val argb = android.graphics.Color.HSVToColor(floatArrayOf(hue, saturation, value))
    fun apply() {
        model.theme.prefs = model.theme.prefs.copy(accent = String.format(java.util.Locale.US, "#%06x",
            android.graphics.Color.HSVToColor(floatArrayOf(hue, saturation, value)) and 0xffffff))
    }
    BookSheet(dismiss, medium = true) {
        Column(Modifier.padding(24.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
            Heading("Own colour")
            Box(Modifier.size(64.dp).clip(CircleShape).background(Color(argb)).align(Alignment.CenterHorizontally))
            Secondary("Hue")
            IOSSlider(hue, { hue = it; apply() }, range = 0f..360f, tint = Color(argb))
            Secondary("Saturation")
            IOSSlider(saturation, { saturation = it; apply() }, tint = Color(argb))
            Secondary("Brightness")
            IOSSlider(value, { value = it; apply() }, range = .3f..1f, tint = Color(argb))
        }
    }
}

enum class SettingsTopic(val title: String, val hint: String, val icon: androidx.compose.ui.graphics.vector.ImageVector, val color: Color) {
    appearance("Appearance", "Background, colour and covers", Icons.Default.Palette, Color(0xffaf52de)),
    home("Overview and Discovery", "Start page, sections and catalog", Icons.Default.Home, Color(0xffff9500)),
    reading("Reading", "Page turn, text and screen", Icons.Default.Book, Color(0xffa2845e)),
    listening("Listening", "Speed, skipping and sleep timer", Icons.Default.Headphones, Color(0xffff2d55)),
    goals("Goals and saved", "Daily and yearly goal, authors", Icons.Default.TrackChanges, Color(0xffff3b30)),
    sync("Sync and tracking", "Other servers, AniList, Hardcover", Icons.Default.Sync, Color(0xff34c759)),
    downloads("Sources and downloads", "Connections, language and Wi-Fi", Icons.Default.Download, Color(0xff007aff)),
    data("Storage and backup", "Storage, backup, history and reset", Icons.Default.Storage, Color(0xff8e8e93)),
    about("About", "Version and updates", Icons.Default.Info, Color(0xff5856d6)),
}

private val topicGroups = listOf(
    listOf(SettingsTopic.appearance, SettingsTopic.home),
    listOf(SettingsTopic.reading, SettingsTopic.listening, SettingsTopic.goals),
    listOf(SettingsTopic.sync, SettingsTopic.downloads, SettingsTopic.data),
    listOf(SettingsTopic.about))

/** The list of topics. Each one opens its own page. */
@Composable
fun SettingsView(model: AppModel, insets: PaddingValues) {
    Page(insets, horizontal = 0) {
        item {
            FormSection {
                FormRow(model.username, icon = Icons.Default.AccountCircle, subtitle = "Profiles", divider = false,
                    onClick = { model.router.push(Route.profiles) })
            }
        }
        topicGroups.forEach { topics ->
            item {
                FormSection {
                    topics.forEach { topic -> TopicRow(topic) { model.router.push(Route.settingsTopic(topic)) } }
                }
            }
        }
    }
}

@Composable
private fun TopicRow(topic: SettingsTopic, open: () -> Unit) {
    Row(Modifier.fillMaxWidth().clickable(role = androidx.compose.ui.semantics.Role.Button, onClick = open)
        .padding(horizontal = 16.dp, vertical = 11.dp), Arrangement.spacedBy(14.dp), Alignment.CenterVertically) {
        Box(Modifier.size(32.dp).clip(androidx.compose.foundation.shape.RoundedCornerShape(9.dp)).background(topic.color),
            contentAlignment = Alignment.Center) { Icon(topic.icon, null, Modifier.size(19.dp), tint = Color.White) }
        Column(Modifier.weight(1f)) {
            Text(topic.title, fontSize = 17.sp)
            Text(topic.hint, color = Theme.secondary, style = Theme.caption)
        }
        Icon(Icons.Default.ChevronRight, null, tint = Theme.secondary)
    }
}

@Composable
fun SettingsTopicView(model: AppModel, topic: SettingsTopic, insets: PaddingValues) {
    val theme = model.theme
    val p = theme.prefs
    var picking by remember { mutableStateOf(false) }
    var reset by remember { mutableStateOf(false) }
    var clearCovers by remember { mutableStateOf(false) }
    var storageRevision by remember { mutableIntStateOf(0) }
    val chapters = p.onlineChapters ?: model.app.storage.getBoolean("aio.onlineChapters", true)
    val accent = LocalAccent.current
    Page(insets, horizontal = 0) {
        when (topic) {
        SettingsTopic.appearance -> {
            item {
                FormSection(header = "Background") {
                    Swatches("Theme", Theme.backgrounds.entries.map {
                        Triple(it.key, it.key.replaceFirstChar(Char::uppercase), Theme.rgb(it.value))
                    }, p.theme) { theme.prefs = p.copy(theme = it) }
                }
            }
            item {
                FormSection(header = "Accent colour") {
                    Swatches("Colour", listOf("Automatic", "Peach", "Gold", "Mint", "Blue", "Lilac", "Rose", "Coral", "Lime")
                        .map { name ->
                            val code = Theme.accents[name].orEmpty()
                            Triple(code, name, if (code.isEmpty()) accent else Theme.rgb(code))
                        }, p.accent) { theme.prefs = p.copy(accent = it) }
                    FormRow("Own colour", chevron = false, onClick = { picking = true }) {
                        Box(Modifier.size(26.dp).clip(CircleShape).background(accent))
                    }
                }
            }
            item {
                FormSection(header = "Display") {
                    PickerRow("Animations", p.motion, listOf("full" to "Full", "reduced" to "Reduced")) {
                        theme.prefs = p.copy(motion = it)
                    }
                    PickerRow("Cover size", p.covers, sizeOptions) { theme.prefs = p.copy(covers = it) }
                    PreferenceSwitch("Short titles", p.shortTitles) { theme.prefs = p.copy(shortTitles = it) }
                    PreferenceSwitch("Haptics", p.haptics) { theme.prefs = p.copy(haptics = it) }
                }
            }
        }
        SettingsTopic.home -> {
            item {
                FormSection(header = "Start") {
                    PickerRow("Start page", p.start, AppTab.entries.filter { it != AppTab.search }.map { it.title to it.title }) {
                        theme.prefs = p.copy(start = it)
                    }
                }
            }
            item {
                FormSection(header = "Shown on Overview") {
                    PreferenceSwitch("Statistics", p.homeStats) { theme.prefs = p.copy(homeStats = it) }
                    PreferenceSwitch("Yearly goal", p.homeGoal) { theme.prefs = p.copy(homeGoal = it) }
                    PreferenceSwitch("Recently added", p.homeRecent) { theme.prefs = p.copy(homeRecent = it) }
                    PreferenceSwitch("Wishlist", p.homeWishlist) { theme.prefs = p.copy(homeWishlist = it) }
                }
            }
            item {
                FormSection(header = "Discovery") {
                    PickerRow("Start category", p.discoveryKind, catalogKinds.map { it.rawValue to it.singular() }) { value ->
                        theme.prefs = p.copy(discoveryKind = value)
                        model.discoveryCategory = catalogKinds.first { it.rawValue == value }
                    }
                    PickerRow("Language", model.saved.language, discoveryLanguages, select = model.saved::selectLanguage)
                    PreferenceSwitch("Hide titles in my library", p.hideOwned) { theme.prefs = p.copy(hideOwned = it) }
                }
            }
        }
        SettingsTopic.reading -> {
            item {
                FormSection(header = "Reader") {
                    PickerRow("Page turn", p.turn, listOf("flip" to "Curl", "fade" to "Fade", "none" to "Instant"),
                        "For titles you have not set yourself") { theme.prefs = p.copy(turn = it) }
                    PreferenceSwitch("Keep screen on while reading", p.awake) { theme.prefs = p.copy(awake = it) }
                    PickerRow("Default text size", p.textSize, sizeOptions, divider = false) { theme.prefs = p.copy(textSize = it) }
                }
            }
        }
        SettingsTopic.listening -> {
            item {
                FormSection(header = "Playback") {
                    PreferenceSwitch("Skip silence", model.playback.skipSilence, model.playback::changeSkipSilence)
                    PickerRow("Skip buttons", p.skip, listOf("10", "15", "30", "45").map { it to "$it sec" }) {
                        theme.prefs = p.copy(skip = it)
                    }
                    PickerRow("Playback speed", p.speed, listOf("0.8", "1", "1.15", "1.25", "1.5", "1.75", "2").map { it to "$it×" }) {
                        theme.prefs = p.copy(speed = it)
                    }
                    PickerRow("Rewind after a pause", p.rewind,
                        listOf("0" to "Off", "5" to "5 sec", "10" to "10 sec", "30" to "30 sec"),
                        "When you resume after 30 seconds or more") { theme.prefs = p.copy(rewind = it) }
                    PreferenceSwitch("Look up chapters online", chapters) {
                        theme.prefs = p.copy(onlineChapters = it)
                    }
                }
            }
            item {
                FormSection(header = "Night") {
                    PickerRow("Default sleep timer", p.sleep, listOf("0" to "Off") + listOf(15, 30, 45, 60).map { "$it" to "$it min" },
                        "Starts by itself from 10 pm to 5 am", divider = false) { theme.prefs = p.copy(sleep = it) }
                }
            }
        }
        SettingsTopic.goals -> {
            item {
                FormSection(header = "Goals") {
                    PickerRow("Daily goal", "${model.goal}", ActivityHistory.goalMinutes.map { "$it" to "$it min" },
                        divider = model.saved.state != null) { model.goal = it.toInt() }
                    if (model.saved.state != null) Box(Modifier.padding(12.dp)) { YearGoal(model) }
                }
            }
            model.saved.state?.let { saved ->
                item("followed-authors") {
                    FormSection(header = "Followed authors") {
                        if (saved.authors.isEmpty()) FormRow("No followed authors", divider = false)
                        saved.authors.forEach { author ->
                            FormRow(author.name) {
                                GlassButton({ model.saved.unfollow(author.name) }) { Text("Unfollow") }
                            }
                        }
                    }
                }
                item("hidden-titles") {
                    FormSection(header = "Hidden titles") {
                        if (saved.hidden.isEmpty()) FormRow("No hidden titles", divider = false)
                        saved.hidden.forEach { book ->
                            FormRow(book.title, subtitle = book.author) {
                                GlassButton({ model.saved.restore(book.id) }) { Text("Restore") }
                            }
                        }
                    }
                }
            }
            item {
                FormSection(header = "Notifications") {
                    PreferenceSwitch("New books from followed authors", p.notifyAuthors) { theme.prefs = p.copy(notifyAuthors = it) }
                }
            }
        }
        SettingsTopic.sync -> {
            item {
                FormSection(footer = "Progress, bookmarks and statistics of this profile sync by themselves with your server.") {
                    FormRow("Sync", icon = Icons.Default.Sync, onClick = { model.router.push(Route.sync) })
                    FormRow("Tracking", icon = Icons.Default.LibraryBooks, divider = false, onClick = { model.router.push(Route.trackers) })
                }
            }
        }
        SettingsTopic.downloads -> {
            item {
                FormSection(header = "Sources") {
                    FormRow("Connections", icon = Icons.Default.Link, onClick = { model.router.push(Route.connections) })
                    PickerRow("Source language", theme.language, catalogLanguages) { theme.language = it }
                }
            }
            item {
                FormSection(header = "Downloads") {
                    PreferenceSwitch("Wi-Fi only downloads", p.wifiOnly) { theme.prefs = p.copy(wifiOnly = it) }
                }
            }
        }
        SettingsTopic.data -> {
            item {
                FormSection(header = "Storage") {
                    val sizes by produceState<Pair<Long, Long>?>(null, model.titles, storageRevision) {
                        value = withContext(Dispatchers.IO) {
                            val offline = java.io.File(model.directory, "offline")
                            val downloads = offline.listFiles().orEmpty().filter { it.isDirectory && it.name != "covers" }
                                .sumOf { dir -> dir.walkTopDown().filter { it.isFile }.sumOf { it.length() } }
                            val covers = java.io.File(offline, "covers").listFiles().orEmpty().sumOf { it.length() }
                            downloads to covers
                        }
                    }
                    val context = LocalContext.current
                    sizes?.let { (downloads, covers) ->
                        FormRow("Downloads") { Secondary(android.text.format.Formatter.formatShortFileSize(context, downloads)) }
                        FormRow("Cached covers") { Secondary(android.text.format.Formatter.formatShortFileSize(context, covers)) }
                    }
                    FormRow("Clear cover cache", onClick = { clearCovers = true })
                }
            }
            item {
                FormSection(header = "Backup and history") {
                    FormRow("Backup and history", icon = Icons.Default.Archive, divider = false, onClick = { model.router.push(Route.backup) })
                }
            }
            item {
                FormSection(header = "Reset") {
                    FormRow("Reset settings to defaults", destructive = true, divider = false, onClick = { reset = true })
                }
            }
        }
        SettingsTopic.about -> {
            item {
                val context = LocalContext.current
                FormSection(header = "About", footer = Updater.status.ifEmpty { null }) {
                    FormRow("Version", chevron = false) { Secondary(BuildConfig.VERSION_NAME) }
                    val release = Updater.available
                    FormRow(if (release != null) "Update to ${release.version}" else "Check for updates",
                        icon = Icons.Default.SystemUpdate, chevron = false, divider = false,
                        onClick = { if (release != null) Updater.install(context) else Updater.check(context) })
                }
            }
        }
        }
    }
    if (picking) ColourSheet(model, accent) { picking = false }
    if (clearCovers) ConfirmPreference("Clear cover cache?", "Downloaded books and progress are kept.",
        { clearCovers = false }) {
        model.scope.launch { model.covers.clear(); storageRevision++ }
    }
    if (reset) ConfirmPreference("Reset settings?", "Your account, progress and history are kept.", { reset = false }) {
        theme.prefs = Preferences(discoveryLanguage = "", onlineChapters = true)
        theme.language = ""
        model.discoveryCategory = BookKind.audio
        model.goal = ActivityHistory.defaultGoalMinutes
        model.playback.changeSkipSilence(false)
    }
}

private val sizeOptions = listOf("small" to "Small", "medium" to "Medium", "large" to "Large")

@Composable
private fun PreferenceSwitch(title: String, checked: Boolean, change: (Boolean) -> Unit) {
    FormRow(title, chevron = false) { IOSSwitch(checked, change, tint = LocalAccent.current) }
}

@Composable
private fun ConfirmPreference(title: String, message: String, dismiss: () -> Unit, confirm: () -> Unit) {
    ConfirmationDialog(title, message, listOf(BookAction("Confirm") { confirm() }), dismiss)
}

/** Runs one server call for a settings card and keeps its progress and error text. */
@Composable
private fun rememberTask(model: AppModel): Task = remember { Task(model) }

private class Task(private val model: AppModel) {
    var working by mutableStateOf<String?>(null)
    var message by mutableStateOf<String?>(null)
    var failed by mutableStateOf(false)
    val busy get() = working != null

    fun run(note: String, block: suspend () -> Unit) {
        if (busy) return
        working = note
        message = null
        failed = false
        model.scope.launch {
            try { block() }
            catch (e: CancellationException) { throw e }
            catch (e: Exception) { if (!model.expired(e)) { failed = true; message = errorMessage(e) } }
            finally { working = null }
        }
    }

    @Composable
    fun Status(modifier: Modifier = Modifier) {
        working?.let { Secondary(it, modifier) }
        message?.takeIf { !busy }?.let {
            Text(it, modifier, color = if (failed) Theme.destructive else Theme.secondary, style = Theme.caption)
        }
    }
}

@Composable
private fun CardBody(content: @Composable ColumnScope.() -> Unit) =
    Column(Modifier.padding(horizontal = 16.dp, vertical = 12.dp), Arrangement.spacedBy(9.dp), content = content)

@Composable
private fun Buttons(content: @Composable RowScope.() -> Unit) =
    Row(Modifier.horizontalScroll(rememberScrollState()), Arrangement.spacedBy(8.dp), content = content)

@Composable
private fun Action(title: String, enabled: Boolean = true, destructive: Boolean = false, prominent: Boolean = false,
    perform: () -> Unit) {
    GlassButton(perform, enabled = enabled, prominent = prominent) {
        if (destructive) Text(title, color = Theme.destructive) else Text(title)
    }
}

// Sync

@Composable
fun SyncView(model: AppModel, insets: PaddingValues) {
    var overview by remember { mutableStateOf<SyncOverview?>(null) }
    val task = rememberTask(model)
    var syncing by remember { mutableStateOf(false) }
    fun load() = task.run("Loading …") { overview = model.client.syncStatus() }
    LaunchedEffect(Unit) { load() }
    Page(insets, horizontal = 0) {
        item {
            Secondary("Reading and listening positions are the same on all your devices. Connect your servers to share them both ways; the newest position wins.",
                Modifier.padding(horizontal = 32.dp))
        }
        val data = overview
        if (data != null) {
            listOf(SyncService.audiobookshelf, SyncService.bookorbit).forEach { service ->
                item(service.rawValue) {
                    SyncCard(model, service, data.services[service.rawValue], data.serverKey) { overview = it }
                }
            }
            if (data.services.values.any { it.connected }) item {
                Box(Modifier.padding(horizontal = 16.dp)) {
                    Action(if (syncing) "Syncing …" else "Sync now", !task.busy, prominent = true) {
                        syncing = true
                        task.run("Syncing …") {
                            try {
                                model.syncPositions(pull = false)
                                overview = model.client.syncNow()
                                model.syncPositions()
                            } finally { syncing = false }
                        }
                    }
                }
            }
        }
        item { task.Status(Modifier.padding(horizontal = 32.dp)) }
        if (overview == null && task.failed) item { Box(Modifier.padding(16.dp)) { Action("Retry") { load() } } }
    }
}

@Composable
private fun SyncCard(model: AppModel, service: SyncService, state: ServiceState?, serverKey: Boolean,
    updated: (SyncOverview) -> Unit) {
    val name = if (service == SyncService.audiobookshelf) "Audiobookshelf" else "BookOrbit"
    var address by remember(state) { mutableStateOf(state?.url.orEmpty()) }
    var key by remember(state) { mutableStateOf("") }
    var username by remember(state) { mutableStateOf("") }
    var password by remember(state) { mutableStateOf("") }
    var confirm by remember { mutableStateOf(false) }
    val task = rememberTask(model)
    FormSection(header = name) {
        CardBody {
            if (state?.connected == true) {
                Text(if (state.signin) "Connected through your sign-in"
                    else if (state.name.isEmpty()) "Connected" else "Connected as ${state.name}")
                state.status?.let { status ->
                    if (status.ok) {
                        val time = java.time.Instant.ofEpochMilli(status.at).atZone(java.time.ZoneId.systemDefault())
                            .format(java.time.format.DateTimeFormatter.ofPattern("h:mm a", java.util.Locale.US))
                        val matched = status.matched?.let { "$it ${if (it == 1) "title" else "titles"} matched · " }.orEmpty()
                        Secondary("${matched}last synced $time")
                    } else status.error?.let { Text(it, color = Theme.destructive, style = Theme.caption) }
                }
                Action("Disconnect", !task.busy, destructive = true) { confirm = true }
            } else {
                Secondary("Not connected")
                Field("Server address", address) { address = it }
                Field(if (service == SyncService.bookorbit && serverKey) "API key (empty: use the server's key)" else "API key",
                    key, secret = true) { key = it }
                if (service == SyncService.audiobookshelf) {
                    Field("or username", username) { username = it }
                    Field("and password", password, secret = true) { password = it }
                }
                Action("Connect", !task.busy, prominent = true) {
                    task.run("Connecting and matching your library …") {
                        updated(model.client.connectSync(service, address, key, username, password))
                        model.syncPositions()
                    }
                }
            }
            task.Status()
        }
    }
    if (confirm) ConfirmationDialog("Disconnect $name?",
        "Positions are no longer exchanged. Nothing is deleted on either side.",
        listOf(BookAction("Disconnect", destructive = true) {
            task.run("Please wait …") { updated(model.client.disconnectSync(service)) }
        })) { confirm = false }
}

// Tracking

private val TrackerService.label get() = if (this == TrackerService.anilist) "AniList" else "Hardcover"
private val trackers = listOf(TrackerService.anilist, TrackerService.hardcover)

@Composable
fun TrackersView(model: AppModel, insets: PaddingValues) {
    var loaded by remember { mutableStateOf(false) }
    val task = rememberTask(model)
    fun load() = task.run("Loading …") {
        model.tracking.overview = model.client.trackingStatus()
        loaded = true
    }
    LaunchedEffect(Unit) { load() }
    val overview = model.tracking.overview
    Page(insets, horizontal = 0) {
        item {
            Secondary("Your progress is sent while you read or listen. The token is stored on your server, for your account only.",
                Modifier.padding(horizontal = 32.dp))
        }
        if (!loaded) {
            item { task.Status(Modifier.padding(horizontal = 32.dp)) }
            if (task.failed) item { Box(Modifier.padding(16.dp)) { Action("Retry") { load() } } }
        } else {
            trackers.forEach { service -> item(service.rawValue) { TrackerAccount(model, service) } }
            val log = overview?.log.orEmpty().take(8)
            if (log.isNotEmpty()) item("log") {
                FormSection(header = "Recently tracked") {
                    log.forEach { entry ->
                        trackers.forEach { service ->
                            entry.services[service.rawValue]?.let { TrackerMatchRow(model, entry, service, it) }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun TrackerAccount(model: AppModel, service: TrackerService) {
    val context = LocalContext.current
    fun open(url: String) = context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)))
    var token by remember { mutableStateOf("") }
    var client by remember { mutableStateOf("") }
    var confirm by remember { mutableStateOf(false) }
    val task = rememberTask(model)
    val account = model.tracking.overview?.accounts?.get(service.rawValue)
    FormSection(header = service.label) {
        CardBody {
            if (!account.isNullOrEmpty()) {
                Text("Connected as $account")
                Action("Disconnect", !task.busy, destructive = true) { confirm = true }
            } else {
                Secondary(if (service == TrackerService.anilist) "Manga and light novels" else "Books, audiobooks and comics")
                if (service == TrackerService.anilist) {
                    Text("Create an API client ↗", Modifier.clickable { open("https://anilist.co/settings/developer") },
                        color = LocalAccent.current)
                    Secondary("with the redirect URL https://anilist.co/api/v2/oauth/pin")
                    Field("AniList client ID", client, number = true) { client = it }
                    Action("Get your token ↗") {
                        val id = client.trim()
                        if (id.isEmpty() || !id.all { it in '0'..'9' }) { task.failed = true; task.message = "Enter the client ID first." }
                        else {
                            task.message = null
                            open("https://anilist.co/api/v2/oauth/authorize?client_id=$id&response_type=token")
                        }
                    }
                    Secondary("and paste it below.")
                } else {
                    Text("Create an API key ↗", Modifier.clickable {
                        open("https://hardcover.app/account/api/key/new?scope=read:me+read:me:content+read:catalog+read:library+write:library")
                    }, color = LocalAccent.current)
                    Secondary("with the preselected permissions.")
                    Secondary("Copy it and paste it below.")
                }
                Field("Paste token", token, secret = true) { token = it }
                Action("Connect", !task.busy && token.isNotBlank(), prominent = true) {
                    task.run("Checking …") {
                        model.tracking.overview = model.client.connectTracker(service, token.trim())
                        token = ""
                    }
                }
            }
            task.Status()
        }
    }
    if (confirm) ConfirmationDialog("Disconnect ${service.label}?",
        "Progress is no longer sent. Your list on ${service.label} stays as it is.",
        listOf(BookAction("Disconnect", destructive = true) {
            task.run("Checking …") { model.tracking.overview = model.client.disconnectTracker(service) }
        })) { confirm = false }
}

@Composable
private fun TrackerMatchRow(model: AppModel, entry: TrackerLog, service: TrackerService, result: TrackerResult) {
    var editing by remember { mutableStateOf(false) }
    var query by remember { mutableStateOf(entry.title) }
    var found by remember { mutableStateOf<List<TrackerMatch>?>(null) }
    val task = rememberTask(model)
    CardBody {
        Text(entry.title, fontWeight = FontWeight.SemiBold)
        Text(listOf(service.label, result.state, if (result.match == entry.title) "" else result.match)
            .filter { it.isNotEmpty() }.joinToString(" · "), style = Theme.caption,
            color = if (result.ok) Theme.secondary else Theme.destructive)
        if (editing) {
            Field("Search ${service.label}", query) { query = it }
            Action("Search", !task.busy && query.isNotBlank()) {
                found = null
                task.run("Searching …") {
                    val list = model.client.trackerSearch(service, query.trim()).found
                    found = list
                    if (list.isEmpty()) task.message = "Nothing found."
                }
            }
            found?.forEach { candidate ->
                Column(Modifier.fillMaxWidth().clickable(enabled = !task.busy) {
                    task.run("Please wait …") {
                        model.tracking.overview = model.client.linkTracker(service, entry.id, candidate.id, candidate.title)
                        editing = false
                        task.message = "Saved. It applies the next time you read or listen."
                    }
                }.padding(vertical = 4.dp)) {
                    Text(candidate.title, fontWeight = FontWeight.SemiBold, color = LocalAccent.current)
                    Secondary(candidate.detail)
                }
            }
        } else Action(if (result.ok) "Change" else "Match") {
            query = entry.title
            found = null
            task.message = null
            editing = true
        }
        task.Status()
    }
}

// Connections

private val connectionTypes = listOf(ConnectionType.indexer, ConnectionType.prowlarr, ConnectionType.hydra,
    ConnectionType.server, ConnectionType.torbox)

private val ConnectionType.badge get() = when (this) {
    ConnectionType.indexer -> "Newznab"
    ConnectionType.prowlarr -> "Prowlarr"
    ConnectionType.hydra -> "NZBHydra2"
    ConnectionType.server -> "Usenet"
    ConnectionType.torbox -> "TorBox"
}

private val ConnectionType.menuLabel get() = when (this) {
    ConnectionType.indexer -> "Indexer · Newznab"
    ConnectionType.server -> "Usenet · Download server"
    else -> badge
}

private data class Draft(
    val type: ConnectionType, val existingId: String? = null, val label: String = "", val preset: String? = null,
    val address: String = "", val name: String = "", val port: String = "563", val priority: Int = 0,
    val count: String = "4", val username: String = "", val key: String = "",
)

private fun fresh(config: ConnectionsOverview, type: ConnectionType): Draft {
    val entries = if (type == ConnectionType.server) config.servers else config.presets
    val preset = if (type == ConnectionType.indexer || type == ConnectionType.server)
        if ("SceneNZBs" in entries) "SceneNZBs" else entries.keys.sorted().firstOrNull() else null
    return Draft(type, preset = preset, address = preset?.let { entries[it] }.orEmpty(), priority = config.active.size)
}

private fun numberText(value: Any?, fallback: String) =
    value?.toString()?.trim('"')?.takeIf { it.isNotEmpty() && it != "null" } ?: fallback

private suspend fun submit(model: AppModel, draft: Draft, action: ConnectionAction) {
    val server = draft.type == ConnectionType.server
    val result = model.client.configureConnection(action, draft.type, draft.existingId, draft.key,
        draft.preset ?: draft.name, if (server) null else draft.address, if (server) draft.address else null,
        if (server) draft.username else null, if (server) draft.port.toIntOrNull() else null,
        if (server) draft.priority else null, if (server) draft.count.toIntOrNull() else null)
    check(result.ok) { "Invalid server response" }
}

@Composable
fun ConnectionsView(model: AppModel, insets: PaddingValues) {
    var config by remember { mutableStateOf<ConnectionsOverview?>(null) }
    var editor by remember { mutableStateOf<Draft?>(null) }
    var expanded by remember { mutableStateOf(false) }
    var notice by remember { mutableStateOf<String?>(null) }
    val task = rememberTask(model)
    fun load() = task.run("Loading connections …") { config = model.client.connections() }
    fun reload() { model.scope.launch {
        try { config = model.client.connections() }
        catch (e: CancellationException) { throw e } catch (e: Exception) { model.report(e) }
    } }
    LaunchedEffect(Unit) { load() }
    Page(insets, horizontal = 0) {
        item { Secondary("Changes apply to all administrators on this server.", Modifier.padding(horizontal = 32.dp)) }
        item("aidoku-head") {
            FormSection {
                FormRow("Aidoku · Manga and comic sources", chevron = false, divider = false,
                    onClick = { expanded = !expanded }) {
                    Icon(if (expanded) Icons.Default.ExpandLess else Icons.Default.ExpandMore, null)
                }
            }
        }
        if (expanded) item("aidoku") { AidokuSection(model) }
        item { task.Status(Modifier.padding(horizontal = 32.dp)) }
        if (task.failed) item { Box(Modifier.padding(16.dp)) { Action("Retry") { load() } } }
        config?.let { data ->
            data.warnings.forEach { warning ->
                item { Text(warning, Modifier.padding(horizontal = 32.dp), color = Theme.destructive, style = Theme.caption) }
            }
            item("servers") {
                FormSection(header = "Download servers · ${data.active.size}") {
                    if (data.active.isEmpty()) CardBody { Secondary("Configure a TLS server for Usenet downloads.") }
                    data.active.forEachIndexed { index, server ->
                        val draft = Draft(ConnectionType.server, server.name, server.host, address = server.host,
                            name = server.name, username = server.username, port = numberText(server.port, "563"),
                            count = numberText(server.connections, "4"), priority = server.priority)
                        ConnectionRow(model, draft, "${if (index == 0) "Primary" else "Backup $index"} · TLS ${draft.port} · ${draft.count} Connections",
                            null, { editor = draft }, ::reload)
                    }
                }
            }
            item("indexers") {
                FormSection(header = "Indexer") {
                    val hosts = data.sources.mapNotNull { Uri.parse(it.url).host?.lowercase() }.toSet()
                    if (data.builtins.isEmpty() && data.sources.isEmpty())
                        Secondary("Add an indexer to search for titles.", Modifier.padding(16.dp))
                    data.builtins.filter { it.host.lowercase() !in hosts }.forEach { builtin ->
                        val draft = Draft(ConnectionType.indexer, "prowlarr-${builtin.id}", builtin.name,
                            address = builtin.url, name = builtin.name)
                        ConnectionRow(model, draft, "Prowlarr", null, { editor = draft }, ::reload)
                    }
                    data.sources.forEach { source ->
                        val type = ConnectionType.entries.find { it.rawValue == source.type } ?: ConnectionType.indexer
                        val draft = Draft(type, source.id, source.name, address = source.url, name = source.name)
                        ConnectionRow(model, draft, type.badge + " · " + (Uri.parse(source.url).host ?: source.url),
                            "Remove", { editor = draft }, ::reload)
                    }
                }
            }
            item("cloud") {
                FormSection(header = "Cloud") {
                    val draft = Draft(ConnectionType.torbox, "torbox", "TorBox")
                    ConnectionRow(model, draft, if (data.custom) "Custom key" else "Server key",
                        if (data.custom) "Reset" else null, { editor = draft }, ::reload)
                }
            }
            item("new") {
                Box(Modifier.padding(horizontal = 16.dp)) {
                    GlassButton({ editor = fresh(data, ConnectionType.indexer) }, prominent = true) {
                        Icon(Icons.Default.Add, null)
                        Spacer(Modifier.width(6.dp))
                        Text("New connection")
                    }
                }
            }
        }
        notice?.let { item { Secondary(it, Modifier.padding(horizontal = 32.dp)) } }
    }
    val data = config
    val draft = editor
    if (data != null && draft != null) ConnectionEditor(model, data, draft, { editor = null }) {
        notice = "Verified and saved."
        editor = null
        reload()
    }
}

@Composable
private fun ConnectionRow(model: AppModel, draft: Draft, detail: String, removal: String?, edit: () -> Unit,
    reload: () -> Unit) {
    val task = rememberTask(model)
    var confirm by remember { mutableStateOf(false) }
    CardBody {
        Text(draft.label, fontWeight = FontWeight.SemiBold)
        Secondary(detail)
        Buttons {
            Action("Test", !task.busy) {
                task.run("Testing …") {
                    submit(model, draft, ConnectionAction.test)
                    task.message = "✓ Connected"
                }
            }
            Action("Edit", !task.busy, perform = edit)
            if (removal != null) Action(removal, !task.busy, destructive = true) { confirm = true }
        }
        task.Status()
    }
    if (confirm && removal != null) {
        val reset = removal == "Reset"
        ConfirmationDialog(if (reset) "Reset to the server key?" else "Remove connection?",
            if (reset) "“${draft.label}” will be reset." else "“${draft.label}” will be removed for all administrators.",
            listOf(BookAction(removal, destructive = true) {
                task.run("Please wait …") {
                    val result = if (reset) model.client.resetConnections()
                        else model.client.removeConnection(draft.existingId.orEmpty())
                    check(result.ok) { "Invalid server response" }
                    reload()
                }
            })) { confirm = false }
    }
}

@Composable
private fun ConnectionEditor(model: AppModel, config: ConnectionsOverview, initial: Draft, dismiss: () -> Unit,
    saved: () -> Unit) {
    var draft by remember { mutableStateOf(initial) }
    val task = rememberTask(model)
    val context = LocalContext.current
    val server = draft.type == ConnectionType.server
    val presets = if (server) config.servers else config.presets
    val addressLabel = when (draft.type) {
        ConnectionType.server -> "Server"
        ConnectionType.prowlarr, ConnectionType.hydra -> "Base URL"
        else -> "API URL"
    }
    val help = when (draft.type) {
        ConnectionType.indexer -> if (draft.existingId != null) "Changing the URL requires a new API key. Changes apply only to AIOBooks."
            else "Use the API key from your indexer account. Saved connections take priority over Prowlarr."
        ConnectionType.prowlarr -> "Find the API key under Settings → General. All enabled Usenet indexers will be searched. Allow local addresses in INDEXER_ORIGINS."
        ConnectionType.hydra -> "Enter your NZBHydra2 Newznab API key. The server adds /api automatically. Allow local addresses in INDEXER_ORIGINS."
        ConnectionType.server -> "TLS is enabled. Priority determines which server is tried first."
        ConnectionType.torbox -> "Find your API key in TorBox settings. It replaces the existing key for searches and downloads."
    }
    val invalid = (draft.existingId == null && draft.key.isEmpty()) ||
        (draft.type != ConnectionType.torbox && draft.address.isBlank()) ||
        (server && ((draft.port.toIntOrNull() ?: 0) !in 1..65535 || (draft.count.toIntOrNull() ?: 0) !in 1..100))
    BookSheet({ if (!task.busy) dismiss() }) {
        Column(Modifier.verticalScroll(rememberScrollState()).padding(horizontal = 24.dp).padding(bottom = 32.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Heading(if (draft.existingId == null) "New connection" else "Edit ${draft.label}")
            MenuPicker("Connection", draft.type.rawValue, connectionTypes.map { it.rawValue to it.menuLabel }) { raw ->
                draft = fresh(config, ConnectionType.entries.first { it.rawValue == raw })
                task.message = null
            }
            if (server || draft.type == ConnectionType.indexer) MenuPicker("Provider", draft.preset.orEmpty(),
                presets.keys.sorted().map { it to it } + ("" to "Custom address …")) { choice ->
                val preset = choice.ifEmpty { null }
                draft = fresh(config, draft.type).copy(preset = preset, address = preset?.let { presets[it] }.orEmpty())
            }
            if (draft.preset == null && draft.type in listOf(ConnectionType.indexer, ConnectionType.hydra, ConnectionType.prowlarr))
                Field("Name", draft.name) { draft = draft.copy(name = it) }
            if (draft.type != ConnectionType.torbox) {
                if (draft.preset != null) Secondary("$addressLabel: ${draft.address}")
                else Field(addressLabel, draft.address) { draft = draft.copy(address = it) }
            }
            if (server) {
                Field("TLS port", draft.port, number = true) { draft = draft.copy(port = it) }
                MenuPicker("Priority", "${draft.priority}", (0..maxOf(config.active.size, draft.priority))
                    .map { "$it" to if (it == 0) "Primary" else "Backup $it" }) { draft = draft.copy(priority = it.toInt()) }
                Field("Connections", draft.count, number = true) { draft = draft.copy(count = it) }
                Field("Username", draft.username) { draft = draft.copy(username = it) }
            }
            Field(if (server) "Password" else "API key", draft.key, secret = true) { draft = draft.copy(key = it) }
            if (draft.existingId != null) Secondary("Leave blank to keep the current value")
            Secondary(help)
            if (draft.type == ConnectionType.torbox) Text("Open TorBox ↗", Modifier.clickable {
                context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse("https://torbox.app/settings")))
            }, color = LocalAccent.current)
            Buttons {
                Action("Test", !task.busy && !invalid) {
                    task.run("Testing connection …") {
                        submit(model, draft, ConnectionAction.test)
                        task.message = "Connection successful."
                    }
                }
                Action("Test & save", !task.busy && !invalid, prominent = true) {
                    task.run("Testing connection …") {
                        submit(model, draft, ConnectionAction.save)
                        saved()
                    }
                }
            }
            task.Status()
        }
    }
}
