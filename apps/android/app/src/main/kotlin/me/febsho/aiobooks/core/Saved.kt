package me.febsho.aiobooks.core

import android.icu.lang.UCharacter
import androidx.compose.runtime.*
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.serialization.json.*
import me.febsho.aiobooks.kit.*
import java.text.Normalizer
import java.time.Instant
import java.time.Year
import java.time.ZoneId

val discoveryLanguages = listOf("" to "All", "de" to "German", "en" to "English", "fr" to "French")

private val whitespace = Regex("""[\p{Z}\s\u0085\u001c-\u001f]+""")
private fun identityPart(value: String) = UCharacter.foldCase(Normalizer.normalize(value, Normalizer.Form.NFKC), true)
    .replace(whitespace, " ").trim()

internal fun finishKey(title: String, author: String) =
    "${identityPart(title.replace('|', ' '))}|${identityPart(author.replace('|', ' '))}"

fun AppModel.catalogTitle(book: Book) = if (theme.prefs.shortTitles) book.displayTitle else book.title

fun AppModel.owned(book: Book): LibraryItem? {
    val names = setOf(finishKey(book.title, book.author), finishKey(book.displayTitle, book.author))
    return library.firstOrNull { it.kind == book.kind && finishKey(it.title, it.author) in names }
        ?.let { works.preferred(it) }
}

class SavedController(private val model: AppModel) {
    private val cacheKey = "saved.state.${model.accountID}"
    private val pendingKey = "saved.pending.${model.accountID}"
    private var pending by mutableStateOf(runCatching {
        kitJson.decodeFromString<Map<String, FinishedTitle?>>(model.app.storage.getString(pendingKey, null) ?: "{}")
    }.getOrDefault(emptyMap()))
    var state by mutableStateOf(runCatching {
        model.app.storage.getString(cacheKey, null)?.let { kitJson.decodeFromString<SavedState>(it) }
    }.getOrNull())
        private set
    var news by mutableStateOf<List<Book>>(emptyList())
        private set
    val language: String
        get() {
            val value = model.theme.prefs.discoveryLanguage
                ?: model.app.storage.getString("aio.discoveryLanguage", "").orEmpty()
            return value.takeIf { code -> discoveryLanguages.any { it.first == code } }.orEmpty()
        }
    private var unsupported = false
    private val lock = Mutex()

    fun selectLanguage(value: String) {
        model.theme.prefs = model.theme.prefs.copy(discoveryLanguage = value)
    }

    private val hiddenIds by derivedStateOf { state?.hidden.orEmpty().mapTo(hashSetOf()) { it.id } }
    fun visible(book: Book) = book.id !in hiddenIds &&
        (!model.theme.prefs.hideOwned || model.owned(book) == null) &&
        (language.isEmpty() || book.lang.isEmpty() || book.lang == language)

    private val finished: Map<String, FinishedTitle> get() =
        (state?.finished.orEmpty().associateBy { it.key } + pending).mapNotNull { (key, value) ->
            value?.let { key to it }
        }.toMap()
    val yearlyFinishes: List<FinishedTitle>
        get() {
            val zone = ZoneId.systemDefault()
            val year = Year.now(zone).value
            return finished.values.filter { Instant.ofEpochMilli(it.at).atZone(zone).year == year }.sortedByDescending { it.at }
        }

    val finishedCount get() = finished.size
    val finishedThisYear get() = yearlyFinishes.size

    private suspend fun update(action: String, interactive: Boolean = false, fields: JsonObjectBuilder.() -> Unit = {}): Boolean {
        if (unsupported) return false
        if (model.offline) {
            if (interactive) model.toast = "Connect to update saved titles and goals."
            return false
        }
        return try {
            val next = model.client.saved(action, fields)
            state = next
            model.app.storage.edit().putString(cacheKey, kitJson.encodeToString(SavedState.serializer(), next)).apply()
            true
        } catch (e: CancellationException) {
            throw e
        } catch (e: ClientError.http) {
            if (e.status == 404) {
                unsupported = true
                news = emptyList()
            } else if (interactive) model.report(e)
            false
        } catch (e: Exception) {
            if (interactive) model.report(e) else model.expired(e)
            false
        }
    }

    suspend fun start() {
        lock.withLock {
            if (!update("get")) return
        }
        AuthorNewsWorker.schedule(model)
        syncFinishes()
        refreshNews()
    }

    suspend fun retryStart() {
        if (state == null && !unsupported && !model.offline) start()
    }

    suspend fun refreshNews(refresh: Boolean = false) {
        if (state == null || model.offline) return
        news = refreshAuthorNews(model.app, model.profile, model.client, refresh = refresh)
    }

    fun wish(book: Book) {
        model.scope.launch {
            lock.withLock {
                if (state?.wishlist.orEmpty().any { it.id == book.id }) update("unwish", interactive = true) { put("id", book.id) }
                else update("wish", interactive = true) { put("book", kitJson.encodeToJsonElement(book)) }
            }
        }
    }

    fun follows(author: String) = state?.authors.orEmpty().any { identityPart(it.name) == identityPart(author) }

    fun follow(author: String, permission: () -> Unit = {}) {
        val follow = !follows(author)
        model.scope.launch { changeAuthor(author, follow, permission) }
    }

    fun unfollow(author: String) {
        model.scope.launch { changeAuthor(author, false) {} }
    }

    private suspend fun changeAuthor(author: String, follow: Boolean, permission: () -> Unit) {
        val changed = lock.withLock {
            if (follows(author) == follow) false
            else update(if (follow) "follow" else "unfollow", interactive = true) { put("author", author) }
        }
        if (!changed) return
        if (follow && follows(author) && !model.app.storage.getBoolean("aio.authorNotificationAsked", false)) {
            model.app.storage.edit().putBoolean("aio.authorNotificationAsked", true).apply()
            permission()
        }
        refreshNews(refresh = true)
    }

    fun notificationGranted() {
        model.scope.launch { refreshNews() }
    }

    fun hide(book: Book) = mutate("hide") { put("book", buildJsonObject {
        put("id", book.id)
        put("title", book.title)
        put("author", book.author)
    }) }
    fun restore(id: String) = mutate("unhide") { put("id", id) }
    fun goal(books: Int, kind: String? = null) = mutate("goal") { put("books", books); kind?.let { put("kind", it) } }
    fun mangaUnit(unit: String) = mutate("mangaunit") { put("unit", unit) }

    private fun mutate(action: String, fields: JsonObjectBuilder.() -> Unit) {
        model.scope.launch { lock.withLock { update(action, interactive = true, fields = fields) } }
    }

    fun isFinished(item: LibraryItem) = finishKey(item.title, item.author) in finished

    /** Finished and not started again since: a title that is being repeated belongs to "Continue" once more. */
    fun isSetAside(item: LibraryItem): Boolean {
        val entry = finished[finishKey(item.title, item.author)] ?: return false
        val mark = model.positions[item.id] ?: return true
        return mark.reset == true || mark.done >= .95 || mark.at < entry.at + 60_000
    }

    fun mark(item: LibraryItem, done: Boolean) {
        val key = finishKey(item.title, item.author)
        if (item.title.isBlank() || key.length > 2048 || isFinished(item) == done) return
        queue(key, if (done) FinishedTitle(key, item.title, item.author, item.kind, System.currentTimeMillis()) else null)
        if (done && model.removeFinishedDownloads && model.local(item.id) != null) model.removeDownload(item.id, keepCurrent = true)
    }

    fun unfinish(entry: FinishedTitle) = queue(entry.key, null)

    fun rating(item: LibraryItem): Int {
        val key = finishKey(item.title, item.author)
        return state?.ratings?.firstOrNull { it.key == key }?.stars ?: 0
    }

    /** No stars takes the rating away. */
    fun rate(item: LibraryItem, stars: Int) {
        val key = finishKey(item.title, item.author)
        if (stars == 0) mutate("unrate") { put("key", key) }
        else mutate("rate") {
            put("key", key); put("stars", stars); put("title", item.title); put("author", item.author)
            put("kind", item.kind.rawValue)
        }
    }

    private fun queue(key: String, entry: FinishedTitle?) {
        persistPending(pending + (key to entry))
        model.widget.update(model)
        model.scope.launch { syncFinishes() }
    }

    private fun persistPending(next: Map<String, FinishedTitle?>) {
        pending = next
        model.app.storage.edit().putString(pendingKey, kitJson.encodeToString(next)).apply()
    }

    suspend fun syncFinishes() {
        if (model.offline || !model.active || unsupported) return
        lock.withLock {
            for ((key, entry) in pending) {
                val sent = update(if (entry == null) "unfinish" else "finish") {
                    put("key", key)
                    if (entry != null) {
                        put("title", entry.title)
                        put("author", entry.author)
                        put("kind", entry.kind.rawValue)
                        put("at", entry.at)
                    }
                }
                if (!sent) break
                if (pending[key] == entry) persistPending(pending - key)
            }
        }
    }
}

fun AppModel.finishAction(item: LibraryItem): me.febsho.aiobooks.design.BookAction {
    val finished = saved.isFinished(item)
    return me.febsho.aiobooks.design.BookAction(if (finished) "Mark as not finished" else "Mark as finished") {
        saved.mark(item, !finished)
    }
}
