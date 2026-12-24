package me.febsho.aiobooks.shell

import me.febsho.aiobooks.BuildConfig
import android.Manifest
import android.content.Intent
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.result.contract.ActivityResultContracts
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.SystemBarStyle
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.EnterTransition
import androidx.compose.animation.ExitTransition
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.animation.togetherWith
import androidx.compose.animation.AnimatedVisibility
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
        authorNotifications.launch(Manifest.permission.POST_NOTIFICATIONS)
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
                session.incomingClub = contentResolver.openInputStream(data)?.use { it.readNBytes(ClubNotes.byteLimit + 1) }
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
    CompositionLocalProvider(LocalHaptics provides prefs.haptics) {
        AIOBooksTheme(theme = prefs.theme, accent = prefs.accent,
            kind = model?.category?.rawValue ?: "audio", motion = prefs.motion) {
            Box(Modifier.fillMaxSize().background(Theme.background(prefs.theme))) {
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

@Composable
private fun Shell(model: AppModel) {
    val router = model.router
    val media = router.media
    BackHandler(enabled = media != null || router.top.depth > 0 || router.tab != AppTab.overview) {
        if (media != null || router.top.depth > 0) router.pop() else router.tab = AppTab.overview
    }
    val entry = router.top
    val state = key(entry.key) { rememberBarState() }
    val playing = model.playback.accessory != null
    val calm = LocalReducedMotion.current
    CoverTransitions {
        PauseEffects(media != null) {
            BookScaffold(
                title = entry.route?.title?.takeIf { entry.route !is Route.detail }
                    ?: if (entry.route != null || entry.tab == AppTab.overview) "" else entry.tab.title,
                selected = router.tab.ordinal,
                onSelect = { router.select(AppTab.entries[it]) },
                state = state,
                accessory = if (playing) ({ inline -> MiniPlayer(model, inline) }) else null,
                leading = {
                    if (entry.depth > 0) GlassIconButton(Icons.AutoMirrored.Filled.ArrowBack, "Back", { router.pop() })
                    else if (entry.tab == AppTab.discovery)
                        GlassButton({ model.randomRequested = true }, prominent = true) {
                            androidx.compose.material3.Icon(Icons.Default.Casino, null, Modifier.size(18.dp))
                            androidx.compose.material3.Text("Random")
                        }
                },
                actions = {
                    GlassIconButton(Icons.Default.ArrowCircleDown, "Activity", { router.push(Route.activity) })
                    GlassMenuButton(Icons.Default.AccountCircle, "Account",
                        model.session.profiles.filter { it != model.session.current }.map { profile ->
                            BookAction("Switch to ${profile.username}", Icons.Default.Person) { model.session.switchTo(profile) }
                        } + listOf(
                            BookAction("Profiles", Icons.Default.Group) { router.push(Route.profiles) },
                            BookAction("Settings", Icons.Default.Settings) { router.push(Route.settings) },
                            BookAction("Connections", Icons.Default.Lan) { router.push(Route.connections) },
                            BookAction("Sign out", Icons.Default.Logout, destructive = true) { model.signOut() }))
                    if (entry.route == null && entry.tab == AppTab.statistics)
                        GlassIconButton(Icons.Default.History, "History", { router.push(Route.history) })
                }
            ) { insets ->
                AnimatedContent(entry, contentKey = { it.key }, transitionSpec = {
                    val push = targetState.tab == initialState.tab && targetState.depth > initialState.depth
                    if (calm) EnterTransition.None togetherWith ExitTransition.None
                    else (if (push) fadeIn(tween(240)) + slideInHorizontally(Motion.smooth()) { it / 4 }
                        else fadeIn(tween(240))) togetherWith fadeOut(tween(200))
                }, label = "page") { shown ->
                    CoverDestination(this) { Screen(model, shown, insets) }
                }
            }
        }
        AnimatedVisibility(media != null,
            enter = if (calm) EnterTransition.None else slideInVertically(Motion.smooth()) { it } + fadeIn(),
            exit = if (calm) ExitTransition.None else slideOutVertically(Motion.smooth()) { it } + fadeOut()) {
            var shown by remember { mutableStateOf(media) }
            if (media != null) shown = media
            shown?.let { presentation ->
                key(presentation.item.id) {
                    Box(Modifier.fillMaxSize().background(Theme.background(model.theme.prefs.theme))) {
                        if (presentation.item.kind == BookKind.audio) AudioPlayerView(model, presentation.item)
                        else ReaderView(model, presentation.item)
                    }
                }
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
            BookToast(model.toast, { model.toast = null }, Modifier.align(Alignment.TopCenter).statusBarsPadding())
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
        Route.connections -> ConnectionsView(model, insets)
        Route.sync -> SyncView(model, insets)
        Route.trackers -> TrackersView(model, insets)
        Route.backup -> BackupView(model, insets)
        Route.profiles -> ProfilesView(model, insets)
        is Route.editor -> MetadataEditorView(model, route.itemID, insets)
        is Route.detail -> DetailView(model, route.book, route.source, insets)
        is Route.Page -> route.content(insets)
    }
}
