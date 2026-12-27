package me.febsho.aiobooks.shell

import androidx.compose.ui.draw.clip
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.clickable
import me.febsho.aiobooks.feature.library.LibrarySourcesSheet
import me.febsho.aiobooks.feature.settings.AdminPanel
import me.febsho.aiobooks.feature.extras.Celebrations
import me.febsho.aiobooks.feature.extras.BookOpening
import me.febsho.aiobooks.feature.club.readUpTo
import me.febsho.aiobooks.BuildConfig
import kotlinx.coroutines.launch
import android.Manifest
import android.content.Intent
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.result.contract.ActivityResultContracts
import androidx.activity.compose.BackHandler
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.SystemBarStyle
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.EnterTransition
import androidx.compose.animation.ExitTransition
import androidx.compose.animation.core.tween
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.ui.unit.dp
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.lerp
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.zIndex
import androidx.compose.ui.graphics.toArgb
import kotlinx.coroutines.CancellationException
import me.febsho.aiobooks.core.*
import me.febsho.aiobooks.design.*
import me.febsho.aiobooks.feature.catalog.*
import me.febsho.aiobooks.feature.club.ClubStore
import me.febsho.aiobooks.feature.home.*
import me.febsho.aiobooks.feature.library.*
import me.febsho.aiobooks.feature.settings.*
import me.febsho.aiobooks.kit.*

class MainActivity : ComponentActivity() {
    private val session get() = (application as BooksApp).session
    private val authorNotifications = registerForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        if (granted) session.model?.saved?.notificationGranted()
    }

    internal fun requestAuthorNotifications() {
        if (android.os.Build.VERSION.SDK_INT >= 33) authorNotifications.launch(Manifest.permission.POST_NOTIFICATIONS)
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge(SystemBarStyle.dark(0), SystemBarStyle.dark(0))
        session.restore(intent)
        if (BuildConfig.DEBUG) intent.getStringExtra("updateFeed")?.let { Updater.feed = it }
        Updater.check(this, quiet = true)
        open(intent)
        setContent { Root(session) }
    }

    override fun onResume() {
        super.onResume()
        session.model?.let { model ->
            model.scope.launch {
                if (model.offline) model.refreshLibrary()
                model.preferences.sync()
                model.saved.syncFinishes()
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        open(intent)
    }

    private fun open(intent: Intent) {
        when (val action = intent.action) {
            ACTION_CONTINUE, ACTION_RANDOM, ACTION_AUTHOR_NEWS -> {
                session.requestShortcut(action)
                return
            }
        }
        val data = intent.data ?: return
        if (data.scheme == "content" || data.scheme == "file") {
            intent.data = null
            try {
                session.incomingClub = contentResolver.openInputStream(data)?.use { it.readUpTo(ClubNotes.byteLimit + 1) }
            } catch (e: Exception) { session.clubError = e.message }
            return
        }
        val token = data.lastPathSegment.orEmpty()
        if (data.scheme == "aiobooks" && data.host == "continue" && token.matches(Regex("[0-9a-f]{32}")))
            session.requestTitle(token)
    }
}

@Composable
private fun Root(session: Session) {
    val model = session.model
    val prefs = session.theme.prefs
    val artwork = model?.let { active ->
        val recent = active.library.filter { !it.cover.isBlank() && active.positions[it.id]?.reset != true }
            .maxByOrNull { active.positions[it.id]?.at ?: 0L }?.takeIf { active.positions[it.id] != null }
        val ring = active.overviewCover.takeIf {
            active.router.tab == AppTab.overview && active.router.top.route == null && active.router.media == null
        }
        active.router.media?.item?.cover ?: ring ?: active.lastOpenedCover ?: (active.playback.accessory ?: recent)?.cover
    }
    val automatic by produceState<Color?>(null, model?.accountID, artwork, prefs.accent) {
        if (model == null || artwork.isNullOrBlank() || (prefs.accent.isNotBlank() && prefs.accent != "Automatic")) {
            value = null
        } else try {
            val cover = model.covers.cached(artwork, 160)
                ?: kotlinx.coroutines.withTimeoutOrNull(8_000) { model.covers.image(artwork, 160) }
            val color = cover?.let { artworkColors(it).firstOrNull() }
            value = color?.let {
                val hsv = FloatArray(3)
                android.graphics.Color.colorToHSV(it.toArgb(), hsv)
                Color.hsv(hsv[0], hsv[1].coerceIn(.30f, .65f), hsv[2].coerceIn(.84f, .96f))
            }
        } catch (e: CancellationException) { throw e }
        catch (_: Exception) { value = null }
    }
    CompositionLocalProvider(LocalHaptics provides prefs.haptics,
        LocalBackdrop provides BackdropSetting(prefs.backdrop, prefs.backdropWhere == "everywhere")) {
        AIOBooksTheme(theme = prefs.theme, accent = prefs.accent,
            kind = model?.category?.rawValue ?: "audio", motion = prefs.motion,
            reducedTransparency = prefs.reduceTransparency, automatic = automatic) {
            BoxWithConstraints(Modifier.fillMaxSize().background(Theme.background(prefs.theme))) {
                val window = BookWindow(maxWidth, maxHeight)
                CompositionLocalProvider(LocalBookWindow provides window) {
                    when {
                        model != null -> key(model.accountID) { Shell(model) }
                        session.restoring -> LoadingView("AIOBooks", Modifier.align(Alignment.Center))
                        else -> SignInView(session)
                    }
                    val release = Updater.available
                    if (Updater.offered && release != null) {
                        val context = androidx.compose.ui.platform.LocalContext.current
                        ConfirmationDialog("Version ${release.version} is available",
                            release.notes.take(400).ifBlank { "Update AIOBooks now?" },
                            listOf(BookAction("Update") { Updater.install(context) }), { Updater.offered = false })
                    }
                }
            }
        }
    }
}

@Composable
private fun Shell(model: AppModel) {
    val router = model.router
    val media = router.media
    BackHandler(enabled = media != null || router.canGoBack, onBack = router::pop)
    val entry = router.top
    val pageState = rememberSaveableStateHolder()
    val retained = router.retainedKeys
    var previousKeys by remember { mutableStateOf(retained) }
    // A page that comes back keeps its scroll position, so its bars have to remember theirs too.
    val density = LocalDensity.current.density
    val bars = remember(density) { mutableMapOf<Any, BarState>() }
    SideEffect {
        (previousKeys - retained).forEach { pageState.removeState(it); bars.remove(it) }
        previousKeys = retained
    }
    val state = bars.getOrPut(entry.key) { BarState(density) }
    val playing = model.playback.accessory != null
    val calm = LocalReducedMotion.current
    val window = LocalBookWindow.current
    var signingIn by remember { mutableStateOf(false) }
    CoverTransitions {
        val locations = LocalCoverLocations.current
        var opened by remember { mutableStateOf<MediaPresentation?>(null) }
        var origin by remember { mutableStateOf<Rect?>(null) }
        val zoom = remember { Animatable(0f) }
        LaunchedEffect(media, calm) {
            if (media != null) {
                val start = media.source?.let { locations?.get(it) }
                if (!calm && !window.wide && start != null && !start.isEmpty) {
                    opened = media
                    origin = start
                    zoom.snapTo(0f)
                    zoom.animateTo(1f, Motion.spring(.37f, .04f))
                } else {
                    opened = null
                    origin = null
                }
            } else if (opened != null) {
                if (!calm) zoom.animateTo(0f, Motion.spring(.34f, .02f))
                opened = null
                origin = null
            }
        }
        PauseEffects(media != null) {
            BookScaffold(
                title = entry.route?.title?.takeIf { entry.route !is Route.detail && entry.route !is Route.libraryDetail }
                    ?: if (entry.route != null || entry.tab == AppTab.overview) "" else entry.tab.title,
                selected = router.tab.ordinal,
                onSelect = { router.select(AppTab.entries[it]) },
                state = state,
                accessory = if (playing) ({ inline -> MiniPlayer(model, inline) }) else null,
                leading = {
                    if (entry.route != null) GlassIconButton(Icons.AutoMirrored.Filled.ArrowBack, "Back", { router.pop() })
                    else if (entry.tab == AppTab.discovery)
                        GlassIconButton(Icons.Default.Casino, "Random title", { model.randomRequested = true })
                },
                actions = {
                    if (entry.route == null && entry.tab == AppTab.overview)
                        GlassIconButton(Icons.Default.Tune, "Edit Overview", { model.editingOverview = true })
                    val accountActions = listOf(
                            BookAction(model.username, Icons.Default.Person) { router.push(Route.profiles) },
                            BookAction("Settings", Icons.Default.Settings) { router.push(Route.settings) },
                            BookAction("Sign out", Icons.Default.Logout, destructive = true) { model.signOut() })
                    val picture = model.avatar
                    if (picture == null) GlassMenuButton(Icons.Default.AccountCircle, "Account", accountActions)
                    else {
                        var open by remember { mutableStateOf(false) }
                        GlassMenu(open, { open = false }, accountActions) {
                            // As large as an icon button, so the bar stays level.
                            Box(Modifier.size(48.dp).clip(CircleShape).clickable(onClickLabel = "Account") { open = true },
                                contentAlignment = Alignment.Center) { AvatarImage(picture, 34.dp) }
                        }
                    }
                    if (entry.route == null && entry.tab == AppTab.statistics)
                        GlassIconButton(Icons.Default.History, "History", { router.push(Route.history) })
                }
            ) { insets ->
                AnimatedContent(entry, contentKey = { it.key }, transitionSpec = {
                    val push = targetState.tab == initialState.tab && targetState.depth > initialState.depth
                    if (calm || targetState.route is Route.detail || initialState.route is Route.detail)
                        EnterTransition.None togetherWith ExitTransition.None
                    else (if (push) fadeIn(tween(240)) + slideInHorizontally(Motion.smooth()) { it / 4 }
                        else fadeIn(tween(240))) togetherWith fadeOut(tween(200))
                }, label = "page") { shown ->
                    CoverDestination(this) { pageState.SaveableStateProvider(shown.key) { Screen(model, shown, insets) } }
                }
            }
        }
        media?.let { presentation ->
            key(presentation.item.id) {
                Box(Modifier.fillMaxSize().background(Theme.background(model.theme.prefs.theme))) {
                    if (presentation.item.kind == BookKind.audio) AudioPlayerView(model, presentation.item,
                        coverVisible = window.wide || opened?.item?.id != presentation.item.id || zoom.value >= .96f)
                    else BookOpening(model, presentation.item) { ReaderView(model, presentation.item) }
                }
            }
        }
        val zoomCover = opened
        val start = origin
        if (!calm && !window.wide && zoomCover != null && start != null &&
            // A reader opens as a book of its own; a second flying cover would lie on top of it.
            (media == null || zoomCover.item.kind == BookKind.audio && zoom.value < .995f)) {
            BoxWithConstraints(Modifier.fillMaxSize().zIndex(2f)) {
                val density = LocalDensity.current
                val top = WindowInsets.statusBars.asPaddingValues().calculateTopPadding().value
                val bottom = WindowInsets.navigationBars.asPaddingValues().calculateBottomPadding().value
                val audio = zoomCover.item.kind == BookKind.audio
                val width = if (audio) minOf(460f, maxWidth.value - 56f, maxOf(132f, maxHeight.value - top - bottom - 448f))
                    else minOf(maxWidth.value * .86f, (maxHeight.value - top - bottom) * .6f)
                val height = if (audio) width else width / .68f
                val x = (maxWidth.value - width) / 2f
                val y = if (audio) top + 70f else (maxHeight.value - height) / 2f
                val end = with(density) { Rect(x.dp.toPx(), y.dp.toPx(), (x + width).dp.toPx(), (y + height).dp.toPx()) }
                val box = lerp(start, end, zoom.value.coerceIn(0f, 1f))
                val book = zoomCover.item
                model.Cover(book.cover, book.title, book.author, book.kind,
                    Modifier.offset { IntOffset(box.left.toInt(), box.top.toInt()) }
                        .width(with(density) { box.width.toDp() })
                        .graphicsLayer { alpha = if (audio) 1f else ((1f - zoom.value) * 5).coerceIn(0f, 1f) },
                    ratio = box.width / maxOf(1f, box.height))
            }
        }
        LaunchedEffect(model.session.incomingClub, model.session.clubError) {
            model.session.clubError?.let { model.failure = it; model.session.clubError = null }
            val data = model.session.incomingClub ?: return@LaunchedEffect
            model.session.incomingClub = null
            try { model.toast = "Book club notes imported for ${ClubStore(model).accept(data.inputStream())}" }
            catch (e: Exception) { model.failure = e.message }
        }
        LaunchedEffect(media) { if (media == null) model.openRequestedTitle() }
        Box(Modifier.fillMaxSize()) {
            if (model.needsSignIn && model.session.connected && media == null) GlassButton({ signingIn = true },
                Modifier.align(Alignment.TopCenter).statusBarsPadding().padding(top = 55.dp)) {
                androidx.compose.material3.Text("Sign in again")
            }
            BookToast(model.toast, { model.toast = null }, Modifier.align(Alignment.TopCenter).statusBarsPadding())
            Celebrations(model)
        }
        if (model.streamPick != null) LibrarySourcesSheet(model) {
            model.streamPick = null
            model.streamBookmark = null
            model.streamSource = null
        }
        if (signingIn && model.session.connected) BookSheet({ signingIn = false }) {
            var username by remember { mutableStateOf(model.username) }
            var password by remember { mutableStateOf("") }
            var error by remember { mutableStateOf<String?>(null) }
            var busy by remember { mutableStateOf(false) }
            val scope = rememberCoroutineScope()
            Column(Modifier.fillMaxWidth().padding(20.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Heading("Sign in again")
                Field("Username", username) { username = it }
                Field("Password", password, secret = true) { password = it }
                error?.let { Secondary(it) }
                GlassButton({
                    val secret = password
                    password = ""
                    busy = true
                    scope.launch {
                        try {
                            model.session.reauthenticate(model, username.trim(), secret)
                            signingIn = false
                        } catch (e: kotlinx.coroutines.CancellationException) { throw e }
                        catch (e: Exception) { error = errorMessage(e) }
                        finally { busy = false }
                    }
                }, enabled = username.isNotBlank() && password.isNotBlank() && !busy, prominent = true) {
                    androidx.compose.material3.Text(if (busy) "Signing in…" else "Sign in")
                }
            }
        }
        model.failure?.let { BookAlert("Something went wrong", it, { model.failure = null }) }
    }
}

@Composable
private fun Screen(model: AppModel, entry: Entry, insets: PaddingValues) {
    when (val route = entry.route) {
        null -> when (entry.tab) {
            AppTab.overview -> OverviewView(model, insets)
            AppTab.library -> LibraryView(model, insets)
            AppTab.discovery -> DiscoveryView(model, insets)
            AppTab.statistics -> StatisticsView(model, insets)
            AppTab.search -> SearchView(model, insets)
        }
        Route.history -> HistoryView(model, insets)
        Route.activity -> ActivityView(model, insets)
        Route.settings -> SettingsView(model, insets)
        is Route.settingsTopic -> SettingsTopicView(model, route.topic, insets)
        Route.sync -> SyncView(model, insets)
        Route.trackers -> TrackersView(model, insets)
        Route.backup -> BackupView(model, insets)
        Route.profiles -> ProfilesView(model, insets)
        Route.serverUsers -> ProfilesView(model, insets, management = true)
        Route.admin -> AdminPanel(model, insets)
        is Route.editor -> MetadataEditorView(model, route.itemID, insets)
        is Route.mangaSeries -> MangaSeriesView(model, route.folder, insets)
        is Route.libraryDetail -> LibraryDetailsPage(model, route.fallback, insets)
        is Route.detail -> DetailView(model, route.book, route.source, insets, route.chapter)
        is Route.Page -> route.content(insets)
    }
}
