package me.febsho.aiobooks.core

import androidx.compose.runtime.*
import kotlinx.coroutines.*
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.serialization.json.*
import me.febsho.aiobooks.kit.*
import java.util.UUID

class SharedPreferences(private val model: AppModel) {
    private val storage = model.app.storage
    private val key = "preferences.${model.accountID}"
    var ledger by mutableStateOf(runCatching {
        kitJson.decodeFromString<PreferenceLedger>(storage.getString(key, null) ?: "{}")
    }.getOrDefault(PreferenceLedger()))
        private set
    private var debounce: kotlinx.coroutines.Job? = null
    private var unsupported = false
    private val lock = Mutex()

    inline fun <reified T> value(key: String): T? = ledger[key]?.let {
        runCatching { kitJson.decodeFromJsonElement<T>(it) }.getOrNull()
    }
    inline fun <reified T> put(key: String, value: T) = change(key, kitJson.encodeToJsonElement(value))
    private fun store(next: PreferenceLedger) {
        ledger = next
        storage.edit().putString(key, kitJson.encodeToString(PreferenceLedger.serializer(), next)).apply()
    }
    fun change(key: String, value: JsonElement) {
        val next = ledger.set(key, value, System.currentTimeMillis())
        if (next == ledger) return
        store(next)
        debounce?.cancel()
        debounce = model.scope.launch { delay(1000); sync() }
    }

    suspend fun sync() = lock.withLock {
        if (unsupported || model.offline || !model.active) return@withLock
        try {
            do {
                val sent = ledger.batch()
                val response = model.client.preferences(ledger.rev, sent)
                store(ledger.merge(response, sent))
            } while (sent.isNotEmpty() && ledger.pending.isNotEmpty())
        } catch (e: CancellationException) {
            throw e
        } catch (e: ClientError.http) {
            if (e.status == 404) unsupported = true
        } catch (e: Exception) {
            model.expired(e)
        }
    }

    suspend fun run() {
        while (currentCoroutineContext().isActive) {
            sync()
            delay(60_000)
        }
    }

    val collections: List<Pair<String, UserCollection>> get() =
        (ledger.values.keys + ledger.pending.keys).filter { it.startsWith("collection.") }
            .mapNotNull { key -> value<UserCollection>(key)?.let { key to it } }
            .sortedBy { it.second.created }

    fun createCollection(name: String, item: String? = null, icon: String? = null, rule: SmartRule? = null) {
        if (name.isBlank()) return
        put("collection.${UUID.randomUUID()}", UserCollection(name.trim().take(100), listOfNotNull(item), System.currentTimeMillis(), icon, rule))
    }

    fun updateCollection(key: String, collection: UserCollection) {
        change(key, collectionUpdate(ledger[key] as? JsonObject, collection))
    }

    fun toggleCollection(key: String, item: String) {
        val collection = value<UserCollection>(key) ?: return
        updateCollection(key, collection.copy(items = if (item in collection.items) collection.items - item else collection.items + item))
    }

    fun moveCollectionItem(key: String, item: String, offset: Int) {
        val collection = value<UserCollection>(key) ?: return
        val items = collection.items.toMutableList()
        val index = items.indexOf(item)
        if (index >= 0 && index + offset in items.indices) {
            items.removeAt(index)
            items.add(index + offset, item)
            updateCollection(key, collection.copy(items = items))
        }
    }
}
