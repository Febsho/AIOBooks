package me.febsho.aiobooks.core

import android.app.Application
import android.content.SharedPreferences
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties.*
import android.util.Base64
import androidx.compose.runtime.*
import java.io.File
import java.security.KeyStore
import java.security.MessageDigest
import javax.crypto.*
import javax.crypto.spec.GCMParameterSpec
import kotlinx.coroutines.*
import kotlinx.serialization.*
import me.febsho.aiobooks.kit.*
import okhttp3.*
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull

internal fun hash(value: String) = MessageDigest.getInstance("SHA-256")
    .digest(value.encodeToByteArray()).joinToString("") { "%02x".format(it) }

@Serializable
data class Preferences(
    val accent: String = "", val theme: String = "graphite", val motion: String = "full",
    val start: String = "Overview", val skip: String = "15", val speed: String = "1",
    val rewind: String = "0", val turn: String = "flip",
    val covers: String = "medium", val shortTitles: Boolean = true, val haptics: Boolean = true,
    val homeStats: Boolean = true, val homeGoal: Boolean = true,
    val homeRecent: Boolean = true, val homeWishlist: Boolean = true,
    val discoveryKind: String = "audio", val discoveryLanguage: String? = null,
    val hideOwned: Boolean = false, val sleep: String = "0", val awake: Boolean = true,
    val textSize: String = "medium", val notifyAuthors: Boolean = true, val wifiOnly: Boolean = false,
    val skipSilence: Boolean? = null, val onlineChapters: Boolean? = null, val reduceTransparency: Boolean = false,
    val autoPickSource: Boolean = false,
    /** What lies around a page: "dark" or the "paper" colour. */
    val readerSurround: String = "dark",
    val player: String = "classic", val backdrop: String = "off", val backdropWhere: String = "overview",
)

class ThemePreferences(private val storage: SharedPreferences) {
    private var value by mutableStateOf(runCatching {
        kitJson.decodeFromString<Preferences>(storage.getString("aio.prefs", null) ?: "{}")
    }.getOrDefault(Preferences()))
    var prefs: Preferences
        get() = value
        set(next) {
            value = next
            storage.edit().putString("aio.prefs", kitJson.encodeToString(next)).apply()
        }
    private var source by mutableStateOf(storage.getString("sourceLanguage", "").orEmpty())
    var language: String
        get() = source
        set(next) {
            source = next
            storage.edit().putString("sourceLanguage", next).apply()
        }
    private var fallback by mutableStateOf(storage.getString("sourceLanguageFallback", "").orEmpty())
    var languageFallback: String
        get() = fallback
        set(next) {
            fallback = next
            storage.edit().putString("sourceLanguageFallback", next).apply()
        }
}

internal class SecureStore(private val storage: SharedPreferences) : SessionStore {
    private val alias = "me.febsho.aiobooks.sessions"
    private val key by lazy {
        val ks = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        ks.getKey(alias, null) as? SecretKey ?: KeyGenerator.getInstance(KEY_ALGORITHM_AES, "AndroidKeyStore").run {
            init(KeyGenParameterSpec.Builder(alias, PURPOSE_ENCRYPT or PURPOSE_DECRYPT)
                .setBlockModes(BLOCK_MODE_GCM).setEncryptionPaddings(ENCRYPTION_PADDING_NONE)
                .setKeySize(256).build())
            generateKey()
        }
    }
    private fun cipher() = Cipher.getInstance("AES/GCM/NoPadding")

    @Synchronized override fun load(origin: String): StoredSession? {
        val encoded = storage.getString(hash(origin), null) ?: return null
        return try {
            val bytes = Base64.decode(encoded, Base64.NO_WRAP)
            require(bytes.size >= 28)
            val decoder = cipher()
            decoder.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(128, bytes, 0, 12))
            decoder.updateAAD(origin.encodeToByteArray())
            kitJson.decodeFromString<StoredSession>(decoder.doFinal(bytes, 12, bytes.size - 12).decodeToString())
        } catch (_: AEADBadTagException) {
            remove(origin)
            null
        }
    }

    @Synchronized override fun save(session: StoredSession, origin: String) {
        val encoder = cipher()
        encoder.init(Cipher.ENCRYPT_MODE, key)
        encoder.updateAAD(origin.encodeToByteArray())
        val bytes = encoder.iv + encoder.doFinal(kitJson.encodeToString(session).encodeToByteArray())
        check(storage.edit().putString(hash(origin), Base64.encodeToString(bytes, Base64.NO_WRAP)).commit())
    }

    @Synchronized override fun remove(origin: String) {
        check(storage.edit().remove(hash(origin)).commit())
    }
}

// The JVM kit only accepts HTTP loopback. Reserve a distinct internal origin for
// the emulator so localhost sessions can never be sent to the host machine.
class Endpoint(input: String) {
    private val raw = input.trim().let { if ("://" in it) it else "https://$it" }
    private val parsed = raw.toHttpUrlOrNull() ?: throw ClientError.invalidServerURL
    private val emulator = !parsed.isHttps && parsed.host == "10.0.2.2"
    init {
        if (!parsed.isHttps && !emulator && parsed.host != "localhost") throw ClientError.invalidServerURL
    }
    val address = ServerAddress(if (emulator) raw.replaceFirst("10.0.2.2", "127.0.0.2") else raw)
    val origin = if (emulator) address.url.toString().replaceFirst("127.0.0.2", "10.0.2.2") else address.url.toString()
    val transport = OkHttpClient.Builder().followRedirects(false).followSslRedirects(false).apply {
        if (emulator) addInterceptor { chain ->
            val request = chain.request()
            val original = request.url
            check(original.host == "127.0.0.2" && !original.isHttps && original.port == parsed.port)
            val rewritten = request.newBuilder().url(original.newBuilder().host("10.0.2.2").build()).build()
            chain.proceed(rewritten).newBuilder().request(request).build()
        }
    }.build()
    fun path(value: String): String {
        if (emulator && value.startsWith("$origin/")) return value.removePrefix(origin)
        return value
    }
}

@Serializable
data class Profile(val server: String, val username: String, val key: String = username) {
    val accountID get() = hash("$server\n$key")
}

class BooksApp : Application() {
    val storage by lazy { getSharedPreferences("aiobooks", MODE_PRIVATE) }
    private val store by lazy { SecureStore(getSharedPreferences("sessions", MODE_PRIVATE)) }
    val session by lazy { Session(this) }
    internal val io = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    internal fun client(endpoint: Endpoint, user: String?) =
        AIOBooksClient(endpoint.address, store, endpoint.transport, user)

    // Workers and the visible account must publish through the same manifest owner.
    private val libraries = mutableMapOf<String, OfflineLibrary>()
    @Synchronized internal fun library(id: String) =
        libraries.getOrPut(id) { OfflineLibrary(File(noBackupFilesDir, id)) }
}
