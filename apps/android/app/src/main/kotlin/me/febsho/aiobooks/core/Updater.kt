package me.febsho.aiobooks.core

import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInstaller
import android.net.Uri
import android.provider.Settings
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import java.io.File
import java.io.IOException
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import me.febsho.aiobooks.BuildConfig
import okhttp3.OkHttpClient
import okhttp3.Request

/** Installs newer app releases published on GitHub. */
object Updater {
    private const val FEED = "https://api.github.com/repos/Febsho/AIOBooks/releases?per_page=30"
    private const val TAG = "apps-v"
    private const val ASSET = "AIOBooks-Android.apk"

    data class Release(val version: String, val notes: String, val url: String, val size: Long)

    /** Debug builds can point at a test feed. */
    var feed = FEED

    var available by mutableStateOf<Release?>(null)
        private set
    var status by mutableStateOf("")
    var busy by mutableStateOf(false)
        private set
    var offered by mutableStateOf(false)

    private val scope: CoroutineScope = MainScope()
    private val http by lazy { OkHttpClient() }

    private fun parts(version: String) = version.split(".").map { it.toIntOrNull() ?: 0 }
    private fun newer(a: String, b: String): Boolean {
        val x = parts(a)
        val y = parts(b)
        for (i in 0 until maxOf(x.size, y.size)) {
            val d = (x.getOrElse(i) { 0 }) - (y.getOrElse(i) { 0 })
            if (d != 0) return d > 0
        }
        return false
    }

    private fun latest(): Release? {
        val request = Request.Builder().url(feed).header("Accept", "application/vnd.github+json").build()
        http.newCall(request).execute().use { response ->
            if (!response.isSuccessful) throw IOException("HTTP ${response.code}")
            return Json.parseToJsonElement(response.body.string()).jsonArray.mapNotNull { element ->
                val release = element.jsonObject
                val tag = release["tag_name"]?.jsonPrimitive?.content.orEmpty()
                if (!tag.startsWith(TAG) || release["draft"]?.jsonPrimitive?.content == "true" ||
                    release["prerelease"]?.jsonPrimitive?.content == "true") return@mapNotNull null
                val asset = release["assets"]?.jsonArray?.map { it.jsonObject }
                    ?.firstOrNull { it["name"]?.jsonPrimitive?.content == ASSET } ?: return@mapNotNull null
                Release(tag.removePrefix(TAG), release["body"]?.jsonPrimitive?.content.orEmpty(),
                    asset["browser_download_url"]!!.jsonPrimitive.content, asset["size"]!!.jsonPrimitive.content.toLong())
            }.maxWithOrNull { a, b -> if (newer(a.version, b.version)) 1 else if (newer(b.version, a.version)) -1 else 0 }
        }
    }

    /** `quiet` is the daily check at launch: it speaks up only when there is something to install. */
    fun check(context: Context, quiet: Boolean = false) {
        if (busy) return
        val prefs = context.getSharedPreferences("aio.updates", Context.MODE_PRIVATE)
        val now = System.currentTimeMillis()
        if (quiet && now - prefs.getLong("checked", 0) < 86_400_000 && feed == FEED) return
        busy = true
        if (!quiet) status = "Checking for updates…"
        scope.launch {
            try {
                val release = withContext(Dispatchers.IO) { latest() }
                prefs.edit().putLong("checked", now).apply()
                available = release?.takeIf { newer(it.version, BuildConfig.VERSION_NAME) }
                if (available != null) offered = true
                if (!quiet) status = if (available == null) "You have the latest version." else ""
            } catch (e: CancellationException) { throw e }
            catch (e: Exception) { if (!quiet) status = "Couldn’t check for updates." }
            finally { busy = false }
        }
    }

    fun install(context: Context) {
        val release = available ?: return
        if (busy) return
        val app = context.applicationContext
        if (!app.packageManager.canRequestPackageInstalls()) {
            status = "Allow AIOBooks to install apps, then tap Update again."
            app.startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:${app.packageName}"))
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            return
        }
        busy = true
        status = "Downloading ${release.version}…"
        scope.launch {
            try {
                withContext(Dispatchers.IO) { download(app, release) }
                status = "Installing…"
            } catch (e: CancellationException) { throw e }
            catch (e: Exception) { status = "Couldn’t download the update." }
            finally { busy = false }
        }
    }

    /** Streams the APK straight into an install session. Android rejects a different signing key. */
    private fun download(context: Context, release: Release) {
        val installer = context.packageManager.packageInstaller
        val params = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL).apply {
            setAppPackageName(context.packageName)
            if (android.os.Build.VERSION.SDK_INT >= 31) setRequireUserAction(PackageInstaller.SessionParams.USER_ACTION_NOT_REQUIRED)
        }
        val id = installer.createSession(params)
        try {
            installer.openSession(id).use { session ->
                http.newCall(Request.Builder().url(release.url).build()).execute().use { response ->
                    if (!response.isSuccessful) throw IOException("HTTP ${response.code}")
                    var written = 0L
                    session.openWrite("app.apk", 0, release.size).use { out ->
                        written = response.body.byteStream().copyTo(out)
                        session.fsync(out)
                    }
                    if (written != release.size) throw IOException("Incomplete download")
                }
                val result = PendingIntent.getBroadcast(context, id, Intent(context, UpdateReceiver::class.java),
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_MUTABLE)
                session.commit(result.intentSender)
            }
        } catch (e: Exception) {
            runCatching { installer.abandonSession(id) }
            throw e
        }
    }
}

class UpdateReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        when (intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)) {
            PackageInstaller.STATUS_PENDING_USER_ACTION ->
                androidx.core.content.IntentCompat.getParcelableExtra(intent, Intent.EXTRA_INTENT, Intent::class.java)
                    ?.let { context.startActivity(it.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) }
            PackageInstaller.STATUS_SUCCESS -> Updater.status = ""
            else -> Updater.status = intent.getStringExtra(PackageInstaller.EXTRA_STATUS_MESSAGE)
                ?: "The update couldn’t be installed."
        }
    }
}
