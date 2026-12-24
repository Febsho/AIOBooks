package me.febsho.aiobooks.core

import kotlinx.serialization.KSerializer
import me.febsho.aiobooks.kit.*

internal class CoverageStore<T>(private val model: AppModel, item: LibraryItem, prefix: String,
                                private val serializer: KSerializer<T>, empty: T) {
    private val key = "$prefix.${model.accountID}.${item.id}"
    private val storage = model.app.storage
    var value = runCatching {
        kitJson.decodeFromString(serializer, storage.getString(key, null) ?: "{}")
    }.getOrDefault(empty)
    private var persisted = value

    fun persist() {
        if (value == persisted) return
        persisted = value
        storage.edit().putString(key, kitJson.encodeToString(serializer, value)).apply()
    }
}
