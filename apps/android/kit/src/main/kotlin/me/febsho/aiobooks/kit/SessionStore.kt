package me.febsho.aiobooks.kit

import java.time.Instant
import kotlin.math.roundToLong
import java.util.concurrent.ConcurrentHashMap
import kotlinx.serialization.*
import kotlinx.serialization.descriptors.*
import kotlinx.serialization.encoding.*

// Foundation's default Codable Date representation is seconds since 2001-01-01.
internal object FoundationDate : KSerializer<Instant> {
    override val descriptor = PrimitiveSerialDescriptor("FoundationDate", PrimitiveKind.DOUBLE)
    override fun serialize(encoder: Encoder, value: Instant) =
        encoder.encodeDouble((value.epochSecond - 978307200L) + value.nano / 1e9)
    override fun deserialize(decoder: Decoder): Instant {
        val seconds = decoder.decodeDouble()
        val whole = seconds.toLong()
        return Instant.ofEpochSecond(whole + 978307200L, ((seconds - whole) * 1e9).roundToLong())
    }
}

@Serializable
data class StoredSession(
    val sid: String, val username: String,
    @Serializable(with = FoundationDate::class) val expiresAt: Instant,
    val profileKey: String = username,
) {
    val hasValidCookie get() = sid.isNotEmpty() && sid.all { it.code in 33..126 && it != '"' && it != ',' && it != ';' && it != '\\' }
    override fun toString() = "StoredSession(username=$username, expiresAt=$expiresAt)"
}

interface SessionStore {
    fun load(origin: String): StoredSession?
    fun save(session: StoredSession, origin: String)
    fun remove(origin: String)
}

class MemorySessionStore : SessionStore {
    private val sessions = ConcurrentHashMap<String, StoredSession>()
    override fun load(origin: String) = sessions[origin]
    override fun save(session: StoredSession, origin: String) { sessions[origin] = session }
    override fun remove(origin: String) { sessions.remove(origin) }
}
