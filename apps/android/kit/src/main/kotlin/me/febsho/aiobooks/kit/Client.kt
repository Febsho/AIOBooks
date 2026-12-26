package me.febsho.aiobooks.kit

import java.io.File
import java.io.IOException
import java.net.URI
import java.nio.file.Files
import java.time.Instant
import java.util.concurrent.TimeUnit
import kotlin.coroutines.resumeWithException
import kotlinx.coroutines.*
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.receiveAsFlow
import kotlinx.serialization.*
import kotlinx.serialization.json.*
import okhttp3.*
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.RequestBody.Companion.toRequestBody

sealed class ClientError(message: String? = null) : Exception(message) {
    object invalidServerURL : ClientError()
    object invalidResourceURL : ClientError()
    object invalidResponse : ClientError()
    object invalidSessionCookie : ClientError()
    object sessionChanged : ClientError()
    data class unauthorized(override val message: String? = null) : ClientError(message)
    data class http(val status: Int, override val message: String? = null, val exists: Boolean = false,
        val accountStatus: String? = null) : ClientError(message)
    object previewTimedOut : ClientError()
    object bodyTooLarge : ClientError()
}

data class ResourceResponse(val data: ByteArray, val response: Response)

class ServerAddress(input: String) {
    val url: URI
    private val base: HttpUrl
    init {
        val raw = input.trim().let { if ("://" in it) it else "https://$it" }
        val uri = runCatching { URI(raw) }.getOrNull() ?: throw ClientError.invalidServerURL
        val parsed = raw.toHttpUrlOrNull() ?: throw ClientError.invalidServerURL
        val host = parsed.host
        val octets = host.split('.')
        val loopback = host in listOf("localhost", "::1") ||
            (octets.size == 4 && octets.first() == "127" && octets.all {
                val n = it.toIntOrNull()
                n != null && n in 0..255 && n.toString() == it
            })
        if (uri.rawAuthority == null || '@' in uri.rawAuthority || uri.rawPath !in listOf("", "/") ||
            uri.query != null || uri.fragment != null || (!parsed.isHttps && !loopback))
            throw ClientError.invalidServerURL
        base = parsed
        url = URI(parsed.toString().removeSuffix("/"))
    }
    override fun equals(other: Any?) = other is ServerAddress && url == other.url
    override fun hashCode() = url.hashCode()

    fun resource(path: String): HttpUrl {
        val target = base.resolve(path) ?: throw ClientError.invalidResourceURL
        if (path.isEmpty() || '\\' in path || target.username.isNotEmpty() || target.password.isNotEmpty() ||
            target.fragment != null || target.scheme != base.scheme || target.port != base.port ||
            target.host != base.host || Regex("^(?:https?:)?//[^/]*@", RegexOption.IGNORE_CASE).containsMatchIn(path))
            throw ClientError.invalidResourceURL
        return target
    }
}

private const val SESSION_LIFETIME = 400L * 24 * 60 * 60

class AIOBooksClient(
    val server: ServerAddress,
    private val store: SessionStore = MemorySessionStore(),
    configuration: OkHttpClient = OkHttpClient(),
    profile: String? = null
) {
    private val transport = configuration.newBuilder()
        .followRedirects(false).followSslRedirects(false).cookieJar(CookieJar.NO_COOKIES)
        .authenticator(Authenticator.NONE).cache(null)
        .connectTimeout(180, TimeUnit.SECONDS).readTimeout(180, TimeUnit.SECONDS)
        .writeTimeout(180, TimeUnit.SECONDS).build()
    private val origin = server.url.toString()
    private var storeKey = profile?.let { "$origin\n$it" } ?: origin
    private var session = synchronized(store) {
        store.load(storeKey) ?: profile?.let { name ->
            store.load(origin)?.takeIf { it.profileKey == name }?.also {
                store.save(it, storeKey)
                store.remove(origin)
            }
        }
    }
    @Volatile internal var revision = 0
        private set
    private var authOperation = 0
    private val expiration = Channel<Unit>(Channel.CONFLATED)
    val expirations = expiration.receiveAsFlow()
    val storedUsername get() = synchronized(this) {
        session?.takeIf { it.hasValidCookie && it.username.isNotEmpty() }?.username
    }
    val username get() = synchronized(this) {
        session?.takeIf { it.hasValidCookie && it.expiresAt > Instant.now() }?.username
    }

    val storedProfileKey get() = synchronized(this) { session?.profileKey }
    val profileKey get() = synchronized(this) { session?.profileKey?.takeIf { username != null } }

    suspend fun register(username: String, password: String): Registration =
        decode(execute(makeRequest("/register", fields("username" to username, "password" to password))
            .newBuilder().removeHeader("Cookie").build(), login = true).data)

    suspend fun login(username: String, password: String, expectedProfile: String? = null): UserSession {
        val (operation, request) = synchronized(this) {
            ++authOperation to makeRequest("/Users/AuthenticateByName?aio=1", fields("Username" to username, "Pw" to password))
        }
        val result = execute(request, login = true)
        return synchronized(this) {
            if (operation != authOperation) throw ClientError.sessionChanged
            val user = decode<UserSession>(result.data)
            if (expectedProfile != null && user.accountKey != expectedProfile) throw ClientError.sessionChanged
            val cookie = result.response.headers("Set-Cookie").firstOrNull { it.startsWith("sid=") }?.split(';') ?: throw ClientError.invalidSessionCookie
            if (user.username.isBlank() || user.accountKey.isBlank()) throw ClientError.invalidSessionCookie
            val age = cookie.drop(1).map { it.trim() }.firstOrNull { it.startsWith("max-age=", true) }
                ?.drop(8)?.toLongOrNull() ?: 43200L
            if (age <= 0) throw ClientError.invalidSessionCookie
            val next = StoredSession(cookie.first().drop(4), user.username, Instant.now().plusSeconds(minOf(SESSION_LIFETIME, age)),
                user.accountKey)
            if (!next.hasValidCookie) throw ClientError.invalidSessionCookie
            val key = "$origin\n${user.accountKey}"
            synchronized(store) {
                store.save(next, key)
                if (storeKey == origin && session != null && store.load(origin)?.sid == session?.sid) store.remove(origin)
            }
            storeKey = key
            session = next
            revision++
            user
        }
    }

    suspend fun validateSession(): UserSession {
        val key = profileKey
        val user: UserSession = post("/session")
        if (key != user.accountKey) throw ClientError.sessionChanged
        updateUsername(key, user.username)
        return user
    }

    suspend fun renameAccount(username: String, current: String): ServerAccounts {
        val key = profileKey
        val result: ServerAccounts = post("/server", fields("action" to "rename", "username" to username,
            "current" to current), key)
        updateUsername(key, result.me)
        return result
    }

    @Synchronized
    private fun updateUsername(key: String?, name: String) {
        val old = session ?: throw ClientError.sessionChanged
        if (old.profileKey != key) throw ClientError.sessionChanged
        if (old.username == name) return
        val next = old.copy(username = name)
        synchronized(store) {
            if (store.load(storeKey)?.sid == old.sid) store.save(next, storeKey)
        }
        session = next
    }
    suspend fun logout() {
        val request = synchronized(this) {
            authOperation++
            makeRequest("/logout", emptyMap()).also { invalidateSession() }
        }
        execute(request, login = true)
    }

    private fun invalidateSession() {
        val old = session
        session = null
        revision++
        if (old != null) synchronized(store) {
            val saved = store.load(storeKey)
            if (saved?.sid == old.sid) store.remove(storeKey)
        }
    }

    private fun expireSession() {
        if (session == null) return
        runCatching { invalidateSession() }
        expiration.trySend(Unit)
    }

    private class Revision(val value: Int)

    @Synchronized
    internal fun makeRequest(path: String, body: JSONObject? = null, account: String? = null): Request {
        val current = username
        if (account != null) {
            if (current == null) throw ClientError.unauthorized()
            if (session?.profileKey != account) throw ClientError.sessionChanged
        }
        val builder = Request.Builder().url(server.resource(path)).tag(Revision::class.java, Revision(revision))
        if (current != null) builder.header("Cookie", "sid=" + session!!.sid)
        if (body != null) {
            val bytes = kitJson.encodeToString(body).encodeToByteArray()
            if (bytes.size > 65536) throw ClientError.bodyTooLarge
            builder.header("Content-Type", "application/json").post(bytes.toRequestBody("application/json".toMediaType()))
        }
        return builder.build()
    }

    fun resourceRequest(path: String, range: String? = null, ifNoneMatch: String? = null,
                        ifModifiedSince: String? = null): Request = makeRequest(path).newBuilder().apply {
        range?.let { header("Range", it) }
        ifNoneMatch?.let { header("If-None-Match", it) }
        ifModifiedSince?.let { header("If-Modified-Since", it) }
    }.build()

    suspend fun resource(path: String, range: String? = null, ifNoneMatch: String? = null,
                         ifModifiedSince: String? = null) =
        execute(resourceRequest(path, range, ifNoneMatch, ifModifiedSince))

    internal suspend inline fun <reified T> post(path: String, body: JSONObject = emptyMap(), account: String? = null): T =
        decode(execute(makeRequest(path, body, account)).data)

    internal inline fun <reified T> decode(data: ByteArray): T = try {
        kitJson.decodeFromString<T>(data.decodeToString(throwOnInvalidSequence = true))
    } catch (_: Exception) { throw ClientError.invalidResponse }

    internal suspend fun execute(request: Request, login: Boolean = false): ResourceResponse {
        val result = transport.readResponse(request) { ResourceResponse(it.body.bytes(), it) }
        validate(request, result.response, result.data, login)
        return result
    }

    @Synchronized
    private fun validate(request: Request, response: Response, data: ByteArray? = null, login: Boolean = false) {
        if (!login && request.tag(Revision::class.java)?.value != revision) throw ClientError.sessionChanged
        if (response.isSuccessful || response.code == 304) {
            val current = session
            if (!login && current != null && request.header("Cookie") != null) {
                val now = Instant.now()
                val next = current.copy(expiresAt = now.plusSeconds(SESSION_LIFETIME))
                if (next.expiresAt.epochSecond - current.expiresAt.epochSecond >= 3600) {
                    synchronized(store) {
                        val saved = store.load(storeKey)
                        if (saved?.sid == current.sid) store.save(saved.copy(expiresAt = next.expiresAt), storeKey)
                    }
                    session = next
                }
            }
            return
        }
        val error = data?.let { runCatching { kitJson.parseToJsonElement(it.decodeToString()).jsonObject }.getOrNull() }
        val message = (error?.get("error") as? JsonPrimitive)?.takeIf { it.isString }?.content
        if (response.code == 401) {
            if (!login) expireSession()
            throw ClientError.unauthorized(message)
        }
        val exists = (error?.get("exists") as? JsonPrimitive)?.booleanOrNull == true
        throw ClientError.http(response.code, message, exists, (error?.get("status") as? JsonPrimitive)?.contentOrNull)
    }

    suspend fun downloadResource(path: String, to: File, progress: ((Double) -> Unit)? = null): Response =
        withContext(Dispatchers.IO) {
            val request = resourceRequest(path)
            val temp = File.createTempFile("download", ".part", to.absoluteFile.parentFile)
            try {
                val response = transport.readResponse(request) { http ->
                    val total = http.body.contentLength()
                    val input = http.body.byteStream()
                    temp.outputStream().use { output ->
                        val buffer = ByteArray(65536)
                        var written = 0L
                        var percent = 0
                        while (true) {
                            val n = input.read(buffer)
                            if (n < 0) break
                            output.write(buffer, 0, n)
                            written += n
                            if (total > 0) {
                                val fraction = minOf(1.0, written.toDouble() / total)
                                if ((fraction * 100).toInt() > percent) {
                                    percent = (fraction * 100).toInt()
                                    progress?.invoke(fraction)
                                }
                            }
                        }
                    }
                    http
                }
                validate(request, response)
                Files.move(temp.toPath(), to.toPath())
                response
            } finally { temp.delete() }
        }

    internal suspend fun downloadFiles(paths: Map<File, String>, using: OfflineFileDownloader, progress: (Double) -> Unit) {
        val (sent, requests) = synchronized(this) { revision to paths.mapValues { resourceRequest(it.value) } }
        try {
            using.download(requests, progress)
        } catch (_: ClientError.unauthorized) {
            currentCoroutineContext().ensureActive()
            synchronized(this) {
                if (revision != sent) throw ClientError.sessionChanged
                expireSession()
            }
            throw ClientError.unauthorized()
        }
        if (revision != sent) throw ClientError.sessionChanged
    }
}

internal suspend fun <T> OkHttpClient.readResponse(request: Request, block: (Response) -> T): T =
    suspendCancellableCoroutine { continuation ->
        val call = newCall(request)
        continuation.invokeOnCancellation { call.cancel() }
        call.enqueue(object : Callback {
            override fun onFailure(call: Call, e: IOException) = continuation.resumeWithException(e)
            override fun onResponse(call: Call, response: Response) {
                continuation.resumeWith(runCatching { response.use(block) })
            }
        })
    }
