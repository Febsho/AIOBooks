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

private fun identity(title: String, author: String) = "${identityPart(title)}|${identityPart(author)}"
private fun finishKey(title: String, author: String) = identity(title.replace('|', ' '), author.replace('|', ' '))

fun AppModel.catalogTitle(book: Book) = if (theme.prefs.shortTitles) book.displayTitle else book.title

fun AppModel.owned(book: Book): LibraryItem? {
    val names = setOf(identity(book.title, book.author), identity(book.displayTitle, book.author))
    return library.filter { identity(it.title, it.author) in names }
        .let { matches -> matches.firstOrNull { it.kind == book.kind } ?: matches.firstOrNull() }
}

class SavedController(private val model: AppModel) {
    var state by mutableStateOf<SavedState?>(null)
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

    val finishedThisYear: Int
        get() {
            val zone = ZoneId.systemDefault()
            val year = Year.now(zone).value
            return state?.finished.orEmpty().count { Instant.ofEpochMilli(it.at).atZone(zone).year == year }
        }

    private suspend fun update(action: String, interactive: Boolean = false, fields: JsonObjectBuilder.() -> Unit = {}): Boolean {
        if (unsupported) return false
        if (model.offline) {
            if (interactive) model.toast = "Connect to update saved titles and goals."
            return false
        }
        return try {
            state = model.client.saved(action, fields)
            true
        } catch (e: CancellationException) {
            throw e
        } catch (e: ClientError.http) {
            if (e.status == 404) {
                unsupported = true
                state = null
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
            if (state == null && !update("get")) return
        }
        AuthorNewsWorker.schedule(model)
        checkFinishes()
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
    fun goal(books: Int) = mutate("goal") { put("books", books) }

    private fun mutate(action: String, fields: JsonObjectBuilder.() -> Unit) {
        model.scope.launch { lock.withLock { update(action, interactive = true, fields = fields) } }
    }

    suspend fun checkFinishes() {
        if (state == null || model.offline || !model.active) return
        lock.withLock {
            val known = state?.finished.orEmpty().mapTo(hashSetOf()) { identityPart(it.key) }
            for (item in model.library) {
                val position = model.positions[item.id] ?: continue
                if (position.reset == true || position.done < .98) continue
                val key = finishKey(item.title, item.author)
                if (key in known || item.title.isBlank() || key.length > 2048) continue
                if (!update("finish") {
                        put("key", key)
                        put("title", item.title)
                        put("author", item.author)
                        put("kind", item.kind.rawValue)
                        put("at", position.at.takeIf { it > 0 } ?: System.currentTimeMillis())
                    }) break
                known.add(key)
            }
        }
    }
}
