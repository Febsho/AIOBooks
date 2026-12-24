package me.febsho.aiobooks.core

import androidx.compose.runtime.*
import kotlinx.coroutines.*
import me.febsho.aiobooks.kit.*
import java.io.File
import java.util.UUID

/** Bookmarks and statistics of one profile, shared with its other devices. */
class AccountSync(private val model: AppModel) {
    private val bookmarkFile = File(model.directory, "bookmarks.json")
    private val othersFile = File(model.directory, "activity-others.json")
    var bookmarks by mutableStateOf(read(bookmarkFile, BookmarkShelf.serializer()) ?: BookmarkShelf())
        private set
    /** What the other devices of this profile recorded. Kept, so statistics are complete offline. */
    /** Names of titles that are no longer in the library. */
    var statTitles by mutableStateOf<Map<String, StatTitle>>(emptyMap())
        private set
    var others by mutableStateOf(read(othersFile, ActivityHistory.serializer()) ?: ActivityHistory())
        private set
    private var syncing = false
    // A server older than these features answers with 404.
    private var bookmarksMissing = false
    private var statsMissing = false

    private fun <T> read(file: File, type: kotlinx.serialization.KSerializer<T>): T? =
        runCatching { kitJson.decodeFromString(type, file.readText()) }.getOrNull()

    private fun <T> write(file: File, type: kotlinx.serialization.KSerializer<T>, value: T) {
        val temporary = File(file.path + ".tmp")
        runCatching {
            temporary.writeText(kitJson.encodeToString(type, value))
            check(temporary.renameTo(file))
        }.onFailure { temporary.delete() }
    }

    /** One identity for each installation, as the server adds up the devices of a profile. */
    private val device: String
        get() = model.app.storage.getString("aio.device", null) ?: UUID.randomUUID().toString().also {
            model.app.storage.edit().putString("aio.device", it).apply()
        }

    fun change(edit: (BookmarkShelf) -> BookmarkShelf) {
        bookmarks = edit(bookmarks)
        write(bookmarkFile, BookmarkShelf.serializer(), bookmarks)
        model.scope.launch { sync() }
    }

    suspend fun run() {
        while (true) {
            sync()
            delay(60_000)
        }
    }

    suspend fun sync() {
        if (!model.active || model.offline || syncing) return
        syncing = true
        try {
            if (!bookmarksMissing) syncBookmarks()
            if (!statsMissing) syncActivity()
        } catch (e: CancellationException) { throw e
        } catch (e: Exception) { model.expired(e)
        } finally { syncing = false }
    }

    private suspend fun syncBookmarks() {
        try {
            // Also asks for changes from other devices when there is nothing to send.
            do {
                val sent = bookmarks.unsent
                val remote = model.client.syncBookmarks(sent, model.profile.key)
                if (!model.active) return
                val next = bookmarks.merge(remote, sent)
                if (next != bookmarks) {
                    bookmarks = next
                    write(bookmarkFile, BookmarkShelf.serializer(), next)
                }
            } while (bookmarks.unsent.isNotEmpty())
        } catch (e: ClientError.http) { if (e.status == 404) bookmarksMissing = true else throw e }
    }

    private suspend fun syncActivity() {
        val key = "statsSent.${model.accountID}"
        val since = model.app.storage.getLong(key, 0)
        val latest = model.history.latest
        try {
            for (part in model.history.changes(since).ifEmpty { listOf(ActivityHistory()) }) {
                val reply = model.client.syncActivity(part, device, account = model.profile.key)
                if (!model.active) return
                accept(reply)
            }
            if (latest > since) model.app.storage.edit().putLong(key, latest).apply()
        } catch (e: ClientError.http) { if (e.status == 404) statsMissing = true else throw e }
    }

    private fun accept(reply: ActivityReply) {
        if (model.history.days.values.any { rows -> rows.values.any { it.at <= reply.cleared } })
            model.history = model.history.after(reply.cleared)
        if (reply.titles.isNotEmpty()) statTitles = statTitles + reply.titles
        for ((title, moment) in reply.removed) {
            if (model.history.days.values.any { rows -> (rows[title]?.at ?: Long.MAX_VALUE) <= moment })
                model.history = model.history.without(title, moment)
        }
        if (reply.others.days != others.days) keep(reply.others)
    }

    /** Takes one title out of the statistics on every device of this profile. */
    suspend fun removeActivity(title: String) {
        try {
            val reply = model.client.removeActivity(title, device, model.profile.key)
            if (!model.active) return
            val now = System.currentTimeMillis()
            model.history = model.history.without(title, now)
            keep(others.without(title, now))
            accept(reply)
        } catch (e: kotlinx.coroutines.CancellationException) { throw e }
        catch (e: Exception) { model.report(e) }
    }

    private fun keep(history: ActivityHistory) {
        others = history
        write(othersFile, ActivityHistory.serializer(), history)
    }

    /** Clears statistics and history on every device of this profile. */
    suspend fun clearActivity() {
        if (!statsMissing) try {
            model.client.syncActivity(device = device, clear = true, account = model.profile.key)
        } catch (e: ClientError.http) { if (e.status == 404) statsMissing = true else throw e }
        model.history = ActivityHistory()
        keep(ActivityHistory())
    }

    /** Leaves out what the server already has from the device that made a backup. */
    fun withoutKnown(history: ActivityHistory) = ActivityHistory(history.days.mapValues { (day, rows) ->
        rows.filter { (id, row) -> (others.days[day]?.get(id)?.at ?: 0) < row.at }
    }.filterValues { it.isNotEmpty() })
}
