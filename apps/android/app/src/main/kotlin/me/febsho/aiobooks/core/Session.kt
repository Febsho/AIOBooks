package me.febsho.aiobooks.core

import android.content.Intent
import android.net.ConnectivityManager
import android.net.Network
import kotlinx.coroutines.channels.awaitClose
import kotlinx.coroutines.flow.callbackFlow
import kotlinx.coroutines.flow.distinctUntilChanged
import androidx.compose.runtime.*
import kotlinx.coroutines.*
import kotlinx.coroutines.Job
import me.febsho.aiobooks.BuildConfig
import me.febsho.aiobooks.kit.*

fun errorMessage(error: Throwable): String = when (error) {
    ClientError.sessionChanged -> "That session does not match the current profile."
    ClientError.invalidServerURL -> "Enter an HTTPS server address or use HTTP on localhost."
    is ClientError.unauthorized -> error.message ?: "Please sign in again."
    is ClientError.http -> error.message ?: "Server returned HTTP ${error.status}."
    else -> error.localizedMessage ?: error.javaClass.simpleName
}

class Session internal constructor(val app: BooksApp) {
    val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val storage = app.storage
    private val connectivity = app.getSystemService(ConnectivityManager::class.java)
    var connected by mutableStateOf(connectivity.activeNetwork != null)
        private set

    val theme = ThemePreferences(storage)
    var server by mutableStateOf(storage.getString("serverOrigin", null) ?: "")
    var model by mutableStateOf<AppModel?>(null)
        private set
    var restoring by mutableStateOf(true)
        private set
    var busy by mutableStateOf(false)
        private set
    var message by mutableStateOf<String?>(null)
        private set
    var suggestedUser by mutableStateOf("")
        private set
    var registrationNotice by mutableStateOf(false)
        private set
    private var initialTab: AppTab? = null
    private var finalSave: Job? = null
    private var started = false
    private var pendingBook: String? = null
    private var pendingShortcut: String? = null
    var incomingClub by mutableStateOf<ByteArray?>(null)
    var clubError by mutableStateOf<String?>(null)

    // Below the properties: the first value arrives while the session is still being created.
    init {
        scope.launch {
            callbackFlow {
                val callback = object : ConnectivityManager.NetworkCallback() {
                    override fun onAvailable(network: Network) { trySend(true) }
                    override fun onLost(network: Network) { trySend(connectivity.activeNetwork != null) }
                }
                connectivity.registerDefaultNetworkCallback(callback)
                trySend(connectivity.activeNetwork != null)
                awaitClose { connectivity.unregisterNetworkCallback(callback) }
            }.distinctUntilChanged().collect { available ->
                connected = available
                val active = model ?: return@collect
                if (!available) active.offline = true
                else if (active.offline && !active.needsSignIn) active.scope.launch { active.refreshLibrary() }
            }
        }
    }

    private fun select(profile: Profile) {
        server = profile.server
        suggestedUser = profile.username
        storage.edit().putString("serverOrigin", server).putString("aio.profile", profile.username)
            .putString("aio.profileKey", profile.key).apply()
    }

    internal fun updateUsername(active: AppModel, username: String) {
        if (model !== active) return
        val updated = active.profile.copy(username = username)
        active.profile = updated
        select(updated)
    }

    fun requestTitle(token: String) {
        val active = model
        if (active == null) pendingBook = token else active.requestTitle(token)
    }

    fun requestShortcut(action: String) {
        val active = model
        if (active == null) pendingShortcut = action else active.requestShortcut(action)
    }

    fun restore(intent: Intent) {
        if (started) return
        started = true
        var user: String? = null
        var password: String? = null
        if (BuildConfig.DEBUG) {
            server = intent.getStringExtra("serverURL") ?: server
            val tab = intent.getStringExtra("tab")
            initialTab = AppTab.entries.firstOrNull { it.title.equals(tab, true) || it.name.equals(tab, true) }
            user = intent.getStringExtra("username")
            password = intent.getStringExtra("password")
            intent.removeExtra("password")
        }
        if (user != null && password != null) authenticate(user, password) else authenticate()
    }

    fun register(username: String, password: String) {
        if (busy || model != null || !connected) return
        busy = true
        message = null
        registrationNotice = false
        scope.launch {
            try {
                val endpoint = Endpoint(server)
                val registered = withContext(Dispatchers.IO) { app.client(endpoint, null).register(username, password) }
                if (registered.status != "pending") throw ClientError.invalidResponse
                registrationNotice = true
                message = "Registration submitted. Sign in after the host approves your request."
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                message = errorMessage(e)
            } finally {
                busy = false
            }
        }
    }

    internal fun finish(old: AppModel) {
        if (model !== old) return
        model = null
        suggestedUser = ""
        message = null
        registrationNotice = false
        storage.edit().remove("signedIn.${old.accountID}").remove("aio.profile").remove("aio.profileKey").apply()
        finalSave = scope.launch {
            old.playback.pendingSave?.join()
            old.progress.close()
            old.historySave?.join()
            old.scope.cancel()
            old.widget.clear()
            withContext(Dispatchers.IO) {
                withTimeoutOrNull(5_000) { runCatching { old.client.logout() } }
            }
        }
    }

    suspend fun reauthenticate(active: AppModel, username: String, password: String) {
        val user = withContext(Dispatchers.IO) {
            active.client.login(username, password, expectedProfile = active.profile.key)
        }
        if (model !== active) return
        updateUsername(active, user.username)
        active.needsSignIn = false
        active.refreshLibrary()
        active.preferences.sync()
        active.saved.syncFinishes()
    }

    fun authenticate(user: String? = null, password: String? = null) {
        if (busy || model != null || (user != null && !connected)) return
        // Nothing to restore on a fresh install.
        if (user == null && server.isBlank()) { restoring = false; return }
        busy = true
        message = null
        scope.launch {
            try {
                val endpoint = Endpoint(server)
                val login = user != null && password != null
                val name = if (login || endpoint.origin != storage.getString("serverOrigin", null)) null
                    else storage.getString("aio.profile", null)
                val key = name?.let { storage.getString("aio.profileKey", null) ?: it }
                finalSave?.join()
                val client = withContext(Dispatchers.IO) { app.client(endpoint, key) }
                var offline = false
                var needsSignIn = false
                val profile = if (user != null && password != null) {
                    val authenticated = withContext(Dispatchers.IO) { client.login(user, password) }
                    Profile(endpoint.origin, authenticated.username, authenticated.accountKey)
                } else {
                    val storedName = client.storedUsername ?: name?.takeIf {
                        storage.getBoolean("signedIn.${Profile(endpoint.origin, it, key ?: it).accountID}", false)
                    } ?: return@launch
                    val storedKey = client.storedProfileKey ?: key ?: storedName
                    try {
                        if (!connected) throw java.net.UnknownHostException()
                        val validated = withContext(Dispatchers.IO) { client.validateSession() }
                        Profile(endpoint.origin, validated.username, validated.accountKey)
                    } catch (e: Exception) {
                        if (!e.isConnectivityFailure && e !is ClientError.unauthorized) throw e
                        needsSignIn = e is ClientError.unauthorized
                        offline = true
                        Profile(endpoint.origin, storedName, storedKey)
                    }
                }
                select(profile)
                storage.edit().putBoolean("signedIn.${profile.accountID}", true).apply()
                val tab = if (offline) AppTab.library else initialTab
                    ?: AppTab.entries.find { it.title == theme.prefs.start } ?: AppTab.overview
                val next = withContext(Dispatchers.IO) {
                    AppModel(this@Session, profile, endpoint, client, tab)
                }
                next.offline = offline
                next.needsSignIn = needsSignIn
                next.host = runCatching { withContext(Dispatchers.IO) { client.validateSession().host } }.getOrDefault(false)
                next.playback.attach(next)
                model = next
                initialTab = null
                if (offline) next.startOffline()
                pendingBook?.let(next::requestTitle)
                pendingBook = null
                pendingShortcut?.let(next::requestShortcut)
                pendingShortcut = null
                with(next) {
                    scope.launch { client.expirations.collect { if (client.username == null) expired(ClientError.unauthorized()) } }
                    scope.launch { preferences.run() }
                    scope.launch { playback.run() }
                    if (!offline) scope.launch { refreshLibrary() }
                    scope.launch { catalog.run(next) }
                    scope.launch { tracking.run(next) }
                    scope.launch { account.run() }
                    if (!offline) scope.launch { saved.start() }
                }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                registrationNotice = e is ClientError.http && e.accountStatus == "pending"
                message = when {
                    user == null && e is ClientError.unauthorized -> sessionExpiredMessage
                    e is ClientError.unauthorized -> "Wrong username or password. If you registered, the host may have declined your request."
                    e is ClientError.http && e.accountStatus == "rejected" -> "The host declined your registration."
                    else -> errorMessage(e)
                }
            } finally {
                restoring = false
                busy = false
            }
        }
    }
}

internal const val sessionExpiredMessage = "Your session ended. Sign in to continue."
