package me.febsho.aiobooks.core

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import androidx.work.*
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import me.febsho.aiobooks.kit.*
import me.febsho.aiobooks.shell.MainActivity

private const val CHANNEL = "author-releases"
private val newsLock = Mutex()

internal suspend fun refreshAuthorNews(
    app: BooksApp, profile: Profile, client: AIOBooksClient, refresh: Boolean = false,
): List<Book> =
    newsLock.withLock {
        val storage = app.storage
        val prefix = "aio.authorNews.${profile.accountID}"
        var books = runCatching { kitJson.decodeFromString<List<Book>>(storage.getString(prefix, null) ?: "[]") }
            .getOrDefault(emptyList())
        val now = System.currentTimeMillis()
        val day = TimeUnit.DAYS.toMillis(1)
        if (refresh || now - storage.getLong("$prefix.checked", 0) >= day) {
            books = try {
                client.authorNews()
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                if (refresh) storage.edit().remove(prefix).remove("$prefix.checked").apply()
                return@withLock if (refresh) emptyList() else books
            }
            storage.edit().putString(prefix, kitJson.encodeToString(books)).putLong("$prefix.checked", now).apply()
        }

        if (!ThemePreferences(storage).prefs.notifyAuthors || books.isEmpty() || now - storage.getLong("$prefix.notifiedAt", 0) < day ||
            storage.getString("serverOrigin", null) != profile.server ||
            (storage.getString("aio.profileKey", null) ?: storage.getString("aio.profile", null)) != profile.key ||
            (android.os.Build.VERSION.SDK_INT >= 33 &&
                app.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED)) {
            return@withLock books
        }
        val manager = app.getSystemService(NotificationManager::class.java)
        manager.createNotificationChannel(NotificationChannel(CHANNEL, "New from your authors", NotificationManager.IMPORTANCE_DEFAULT))
        if (!manager.areNotificationsEnabled() || manager.getNotificationChannel(CHANNEL).importance == NotificationManager.IMPORTANCE_NONE)
            return@withLock books
        val notified = storage.getStringSet("$prefix.notified", emptySet()).orEmpty().toMutableSet()
        val fresh = books.distinctBy { it.id }.filter { it.id !in notified }
        if (fresh.isNotEmpty()) {
            val intent = Intent(app, MainActivity::class.java).setAction(ACTION_AUTHOR_NEWS)
            val open = PendingIntent.getActivity(app, 0, intent, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
            manager.notify(prefix, 1, Notification.Builder(app, CHANNEL)
                .setSmallIcon(android.R.drawable.ic_dialog_info)
                .setContentTitle("New from your authors")
                .setContentText(fresh.joinToString(", ") { it.displayTitle })
                .setStyle(Notification.InboxStyle().also { style -> fresh.take(6).forEach { style.addLine(it.displayTitle) } })
                .setContentIntent(open).setAutoCancel(true).build())
            notified.addAll(fresh.map { it.id })
            storage.edit().putStringSet("$prefix.notified", notified).putLong("$prefix.notifiedAt", now).apply()
        }
        books
    }

internal const val ACTION_AUTHOR_NEWS = "me.febsho.aiobooks.AUTHOR_NEWS"

class AuthorNewsWorker(context: Context, params: WorkerParameters) : CoroutineWorker(context, params) {
    override suspend fun doWork(): Result {
        val app = applicationContext as BooksApp
        val server = app.storage.getString("serverOrigin", null) ?: return Result.success()
        val username = app.storage.getString("aio.profile", null) ?: return Result.success()
        val key = app.storage.getString("aio.profileKey", null) ?: username
        val client = app.client(Endpoint(server), key)
        if (client.profileKey == key) refreshAuthorNews(app, Profile(server, username, key), client)
        return Result.success()
    }

    companion object {
        fun schedule(model: AppModel) {
            val request = PeriodicWorkRequestBuilder<AuthorNewsWorker>(1, TimeUnit.DAYS)
                .setConstraints(Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build())
                .setInitialDelay(1, TimeUnit.DAYS).build()
            WorkManager.getInstance(model.app).enqueueUniquePeriodicWork(
                "author-releases", ExistingPeriodicWorkPolicy.KEEP, request)
        }
    }
}
