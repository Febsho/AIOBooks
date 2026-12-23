package me.febsho.aiobooks.kit

import java.io.File
import java.nio.file.Files
import java.nio.file.NoSuchFileException
import java.nio.file.StandardCopyOption.*
import java.time.Instant
import kotlin.math.abs
import kotlinx.coroutines.*
import kotlinx.coroutines.sync.*
import kotlinx.serialization.*

internal inline fun <reified T> File.readJson(): T =
    kitJson.decodeFromString(Files.readAllBytes(toPath()).decodeToString(throwOnInvalidSequence = true))

internal inline fun <reified T> File.writeJson(value: T) {
    val temp = Files.createTempFile(absoluteFile.parentFile.toPath(), ".aio", ".tmp")
    try {
        Files.write(temp, kitJson.encodeToString(value).encodeToByteArray())
        Files.move(temp, toPath(), ATOMIC_MOVE, REPLACE_EXISTING)
    } finally { Files.deleteIfExists(temp) }
}

@Serializable
data class ProgressSnapshot(
    val positions: Map<String, Position> = emptyMap(),
    val pending: Map<String, Position> = emptyMap(),
    val awaitingEcho: Set<String> = emptySet()
)

interface ProgressStore {
    fun load(): ProgressSnapshot
    fun save(snapshot: ProgressSnapshot)
}

class FileProgressStore(val url: File) : ProgressStore {
    override fun load(): ProgressSnapshot = try { url.readJson<ProgressSnapshot>() }
        catch (_: NoSuchFileException) { ProgressSnapshot() }
    override fun save(snapshot: ProgressSnapshot) = url.writeJson(snapshot)
}

sealed class ProgressError : Exception() {
    object invalidPosition : ProgressError()
    object syncInProgress : ProgressError()
}

class ProgressSync(private val client: AIOBooksClient, private val account: String, private val store: ProgressStore? = null) {
    private val lock = Mutex()
    private val sync = Mutex()
    private var closed = false
    @Volatile var snapshot = store?.load() ?: ProgressSnapshot()
        private set

    suspend fun close() = lock.withLock { closed = true }
    fun position(id: String) = snapshot.positions[id]?.takeUnless { it.reset == true }

    suspend fun save(itemID: String, kind: BookKind, position: Position, at: Instant = Instant.now()): Boolean =
        lock.withLock {
            if (!itemID.matches(Regex("[a-f0-9]{32}")) || !position.done.isFinite() ||
                position.value?.isFinite() == false || position.left?.isFinite() == false)
                throw ProgressError.invalidPosition
            val old = position(itemID)
            if (old != null && position.reset != true && old.file == position.file &&
                (old.done >= 0.95) == (position.done >= 0.95) && (old.fileDone == true) == (position.fileDone == true)) {
                val difference = abs(old.done - position.done)
                val same = if (kind == BookKind.audio && old.value != null && position.value != null)
                    abs(old.value - position.value) < 1 else old.value == position.value
                if (difference < 0.001 && same) return@withLock false
                val count = position.count ?: 0
                if (count > 0 && (old.count ?: 0) > 0 && count != old.count && difference < 1.0 / count + 0.001)
                    return@withLock false
            }
            var stamp = if (position.at == 0L) at.toEpochMilli() else position.at
            snapshot.positions[itemID]?.at?.let { if (it >= stamp) stamp = if (it == Long.MAX_VALUE) it else it + 1 }
            val record = itemID to position.copy(at = stamp)
            commit(ProgressSnapshot(snapshot.positions + record, snapshot.pending + record, snapshot.awaitingEcho - itemID))
            true
        }

    suspend fun reset(itemID: String, at: Instant = Instant.now()) {
        save(itemID, BookKind.audio, Position(value = 0.0, reset = true), at)
    }

    private suspend fun <T> exclusive(block: suspend () -> T): T {
        lock.withLock { if (closed) throw ClientError.sessionChanged }
        if (!sync.tryLock()) throw ProgressError.syncInProgress
        try { return block() } finally { sync.unlock() }
    }

    suspend fun flush() = exclusive { flushPending() }

    suspend fun synchronize(itemID: String? = null): Set<String> = exclusive {
        val before = snapshot.positions
        flushPending()
        currentCoroutineContext().ensureActive()
        val pulled = client.pullProgress(itemID, account)
        currentCoroutineContext().ensureActive()
        lock.withLock {
            val positions = snapshot.positions.toMutableMap()
            val pending = snapshot.pending.toMutableMap()
            val echo = snapshot.awaitingEcho.toMutableSet()
            for ((id, remote) in pulled.items) {
                val sent = pending[id]
                val local = positions[id]
                if (sent != null) {
                    if (remote.at <= sent.at) continue
                    pending.remove(id)
                } else if (local != null && local.at >= remote.at) {
                    if (echo.remove(id) && local.file == remote.file && local.value == remote.value &&
                        local.done == remote.done && local.reset == remote.reset && local.count == remote.count &&
                        local.left == remote.left && (local.fileDone == true) == (remote.fileDone == true)) positions[id] = remote
                    continue
                }
                positions[id] = remote
                echo.remove(id)
            }
            if (itemID == null) for ((id, local) in positions) {
                if (id !in pending && local.at > (pulled.items[id]?.at ?: 0L)) pending[id] = local
            }
            commit(ProgressSnapshot(positions, pending, echo))
            positions.keys.filterTo(mutableSetOf()) { positions[it] != before[it] }
        }
    }

    private suspend fun flushPending() {
        for ((id, sent) in snapshot.pending.toSortedMap()) {
            currentCoroutineContext().ensureActive()
            if (snapshot.pending[id] != sent) continue
            val result = client.writeProgress(id, sent, sent.reset == true, account)
            if (!result.ok) throw ClientError.invalidResponse
            lock.withLock {
                val state = snapshot
                if (state.pending[id] != sent) return@withLock
                val newer = result.newer
                commit(ProgressSnapshot(
                    if (newer == null) state.positions else state.positions + (id to newer),
                    state.pending - id, if (newer == null) state.awaitingEcho + id else state.awaitingEcho - id))
            }
        }
    }

    private suspend fun commit(next: ProgressSnapshot) {
        if (closed) throw ClientError.sessionChanged
        if (store != null) withContext(Dispatchers.IO + NonCancellable) {
            store.save(next)
            snapshot = next
        } else snapshot = next
    }
}
