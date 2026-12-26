package me.febsho.aiobooks.feature.settings

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import kotlinx.serialization.json.*
import me.febsho.aiobooks.core.*
import me.febsho.aiobooks.design.FormRow
import me.febsho.aiobooks.design.FormSection
import me.febsho.aiobooks.design.GlassButton
import me.febsho.aiobooks.kit.admin
import me.febsho.aiobooks.shell.*

private val adminTabs = listOf(
    "overview" to "Overview", "streams" to "Streams", "engine" to "Engine", "users" to "Users",
    "analytics" to "Analytics", "sources" to "Sources", "errors" to "Errors", "engine-settings" to "Settings")

@OptIn(ExperimentalLayoutApi::class)
@Composable
fun AdminPanel(model: AppModel, insets: PaddingValues) {
    var tab by remember { mutableStateOf("overview") }
    var data by remember { mutableStateOf<JsonObject?>(null) }
    var error by remember { mutableStateOf<String?>(null) }
    var cache by remember { mutableIntStateOf(96) }
    var ahead by remember { mutableIntStateOf(8) }
    var userAgent by remember { mutableStateOf("AIOBooks/1.1") }
    var status by remember { mutableStateOf("") }
    val context = LocalContext.current
    suspend fun load() {
        try {
            val path = when (tab) {
                "users" -> "users"
                "analytics" -> "analytics"
                "sources" -> "sources"
                "errors" -> "errors"
                "engine-settings" -> "engine"
                else -> "overview"
            }
            data = model.client.admin(path)
            if (path == "overview" || path == "engine") {
                val engine = if (path == "engine") data else model.client.admin("engine")
                engine?.obj("engine")?.let { stats ->
                    stats.long("limit")?.let { cache = (it / 1_048_576).toInt() }
                    stats.int("ahead")?.let { ahead = it }
                }
                engine?.text("userAgent")?.takeIf { it.isNotEmpty() }?.let { userAgent = it }
            }
            model.host = true
            error = null
        } catch (e: CancellationException) { throw e }
        catch (e: Exception) { if (!model.expired(e)) error = errorMessage(e) }
    }
    LaunchedEffect(tab) { load() }
    val overview = data
    val engine = overview?.obj("engine") ?: overview?.takeIf { tab == "engine-settings" }?.obj("engine")
    Page(insets) {
        item { Heading("Admin") }
        item {
            FlowRow(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                adminTabs.forEach { (key, name) ->
                    GlassButton({ tab = key }, prominent = tab == key) { Text(name) }
                }
            }
        }
        error?.let { item { Secondary(it) } }
        when (tab) {
            "users" -> {
                val pending = overview?.arr("pending").orEmpty()
                val users = overview?.arr("users").orEmpty()
                if (pending.isNotEmpty()) item {
                    FormSection(header = "Waiting for approval") {
                        pending.forEachIndexed { index, row ->
                            val item = row.jsonObject
                            FormRow(item.text("name"), subtitle = "Requested", chevron = false, divider = index != pending.lastIndex)
                        }
                    }
                }
                item {
                    FormSection(header = "Profiles") {
                        if (users.isEmpty()) FormRow("No profiles yet.", chevron = false, divider = false)
                        users.forEachIndexed { index, row ->
                            val item = row.jsonObject
                            val role = when {
                                item.flag("host") -> "Host"
                                item.flag("admin") -> "Admin"
                                else -> "Profile"
                            }
                            FormRow(item.text("name") + " · " + role,
                                subtitle = listOf(duration(item.long("seconds")), (item.int("pages") ?: 0).toString() + " pages")
                                    .joinToString(" · "),
                                chevron = false, divider = index != users.lastIndex)
                        }
                    }
                }
            }
            "analytics" -> {
                item {
                    FormSection(header = "Most read titles") {
                        val titles = overview?.arr("titles").orEmpty()
                        if (titles.isEmpty()) FormRow("Reading history appears here after someone opens a title.", chevron = false, divider = false)
                        titles.forEachIndexed { index, row ->
                            val item = row.jsonObject
                            FormRow(item.text("title").ifEmpty { "Title" },
                                subtitle = duration(item.long("seconds")) + " · " + (item.int("pages") ?: 0) + " pages",
                                chevron = false, divider = index != titles.lastIndex)
                        }
                    }
                }
                item {
                    FormSection(header = "Per profile") {
                        val users = overview?.arr("users").orEmpty()
                        if (users.isEmpty()) FormRow("No profile has recorded time yet.", chevron = false, divider = false)
                        users.forEachIndexed { index, row ->
                            val item = row.jsonObject
                            FormRow(item.text("name"), subtitle = duration(item.long("seconds")) + " · " + (item.int("pages") ?: 0) + " pages",
                                chevron = false, divider = index != users.lastIndex)
                        }
                    }
                }
            }
            "sources" -> {
                item {
                    FormSection(header = "Indexer and source queries") {
                        val queries = overview?.arr("queries").orEmpty()
                        if (queries.isEmpty()) FormRow("Outbound source queries will show up after the next search.", chevron = false, divider = false)
                        queries.forEachIndexed { index, row ->
                            val item = row.jsonObject
                            FormRow(item.text("source").ifEmpty { "Source" },
                                subtitle = (item.int("queries") ?: 0).toString() + " queries · " + (item.int("latency") ?: 0) + " ms",
                                chevron = false, divider = index != queries.lastIndex)
                        }
                    }
                }
                item {
                    FormSection(header = "Pulls and fallbacks") {
                        val pulls = overview?.arr("pulls").orEmpty()
                        if (pulls.isEmpty()) FormRow("No download or stream pull has been recorded yet.", chevron = false, divider = false)
                        pulls.forEachIndexed { index, row ->
                            val item = row.jsonObject
                            FormRow((item.text("source").ifEmpty { "Source" }) + " · " + item.text("event"),
                                subtitle = (item.int("n") ?: 0).toString() + " attempts · " + (item.int("latency") ?: 0) + " ms",
                                chevron = false, divider = index != pulls.lastIndex)
                        }
                    }
                }
            }
            "errors" -> item {
                FormSection(header = "Recent errors") {
                    val rows = overview?.arr("errors").orEmpty()
                    if (rows.isEmpty()) FormRow("No errors in the event log.", chevron = false, divider = false)
                    rows.forEachIndexed { index, row ->
                        val item = row.jsonObject
                        FormRow(item.text("source").ifEmpty { item.text("title").ifEmpty { item.text("event") } },
                            subtitle = listOf(item.text("name"), item.text("event"), item.text("detail")).filter { it.isNotEmpty() }.joinToString(" · "),
                            chevron = false, divider = index != rows.lastIndex)
                    }
                }
            }
            "engine-settings" -> item {
                FormSection(header = "Docker · Streaming", footer = "Applied immediately. Connections stay in Settings.") {
                    FormRow("RAM cache $cache MiB", chevron = false) {
                        GlassButton({ cache = (cache + 16).coerceAtMost(512) }) { Text("+") }
                    }
                    FormRow("Read ahead $ahead", chevron = false) {
                        GlassButton({ ahead = (ahead + 1).coerceAtMost(8) }) { Text("+") }
                    }
                    Field("Indexer User-Agent", userAgent) { userAgent = it.take(200) }
                    GlassButton({
                        model.scope.launch {
                            try {
                                model.client.admin("engine", buildJsonObject {
                                    put("cacheMB", cache); put("ahead", ahead); put("userAgent", userAgent)
                                })
                                status = "Saved"
                                load()
                            } catch (e: Exception) { status = errorMessage(e) }
                        }
                    }, prominent = true) { Text("Apply") }
                    if (status.isNotEmpty()) Secondary(status)
                }
            }
            else -> {
                val streams = overview?.arr("streams").orEmpty()
                val jobs = overview?.arr("jobs").orEmpty()
                val servers = engine?.arr("servers").orEmpty()
                if (tab == "overview") item {
                    val library = overview?.obj("library")
                    val machine = overview?.obj("machine")
                    val memory = machine?.obj("memory")
                    FormSection(header = "Server") {
                        FormRow("Live streams", subtitle = streams.count { it.jsonObject.flag("active") }.toString(), chevron = false)
                        FormRow("Active jobs", subtitle = jobs.size.toString(), chevron = false)
                        FormRow("Library", subtitle = (library?.int("total") ?: 0).toString() + " titles · " + (library?.int("streamed") ?: 0) + " streamed", chevron = false)
                        FormRow("CPU load", subtitle = machine?.get("load")?.jsonPrimitive?.contentOrNull ?: "—", chevron = false)
                        FormRow("Memory", subtitle = bytes(context, memory?.get("used")) + " / " + bytes(context, memory?.get("total")), chevron = false, divider = false)
                    }
                }
                if (tab != "streams") {
                    item {
                        FormSection(header = "Download servers") {
                            if (servers.isEmpty()) FormRow("No download server is configured.", chevron = false, divider = false)
                            servers.forEachIndexed { index, row ->
                                val item = row.jsonObject
                                FormRow(item.text("name").ifEmpty { "Download server" },
                                    subtitle = providerDetail(context, item),
                                    chevron = false, divider = index != servers.lastIndex)
                            }
                        }
                    }
                }
                if (tab != "streams") item {
                    FormSection(header = "Usenet engine") {
                        FormRow("Received · 1 min", subtitle = bytes(context, engine?.get("bytes")), chevron = false)
                        FormRow("Streamed", subtitle = bytes(context, engine?.get("streamedBytes")), chevron = false)
                        FormRow("Downloaded", subtitle = bytes(context, engine?.get("downloadedBytes")), chevron = false)
                        FormRow("Received · total", subtitle = bytes(context, engine?.get("totalBytes")), chevron = false)
                        FormRow("RAM cache", subtitle = bytes(context, engine?.get("cache")), chevron = false)
                        FormRow("Failed articles", subtitle = engine?.int("failed")?.toString() ?: "—", chevron = false, divider = false)
                    }
                }
                if (tab != "streams") item {
                    val torrent = overview?.obj("torrent")
                    FormSection(header = "Torrent engine") {
                        FormRow("Status", subtitle = if (torrent?.flag("available") == true) "qBittorrent connected" else "qBittorrent is not reachable", chevron = false)
                        FormRow("Torrents", subtitle = torrent?.int("torrents")?.toString() ?: "0", chevron = false)
                        FormRow("Download", subtitle = bytes(context, torrent?.get("download")) + "/s", chevron = false)
                        FormRow("Upload", subtitle = bytes(context, torrent?.get("upload")) + "/s", chevron = false)
                        FormRow("Fetched", subtitle = bytes(context, torrent?.get("downloaded")) + " / " + bytes(context, torrent?.get("size")), chevron = false, divider = false)
                    }
                }
                if (tab != "engine") {
                    item { Heading("Live streams") }
                    if (streams.isEmpty()) item { Secondary("No title is being read or played right now.") }
                    streams.forEach { row ->
                        val item = row.jsonObject
                        item {
                            Column(Modifier.fillMaxWidth().padding(vertical = 8.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                                Text(item.text("title").ifEmpty { "Stream" }, fontWeight = FontWeight.SemiBold)
                                Secondary(listOfNotNull(item.text("name").takeIf { it.isNotEmpty() }, item.text("source").takeIf { it.isNotEmpty() },
                                    bytes(context, item["sent"]).takeIf { it != "—" }).joinToString(" · "))
                                val size = item.long("size") ?: 0
                                val sent = item.long("sent") ?: 0
                                if (size > 0) LinearProgressIndicator(progress = { (sent.toFloat() / size).coerceIn(0f, 1f) }, modifier = Modifier.fillMaxWidth())
                            }
                        }
                    }
                    item { Heading("Engine jobs") }
                    if (jobs.isEmpty()) item { Secondary("No download or repair is running.") }
                    jobs.forEach { row ->
                        val item = row.jsonObject
                        item {
                            Column(Modifier.fillMaxWidth().padding(vertical = 8.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                                Text(item.text("title").ifEmpty { "Job" }, fontWeight = FontWeight.SemiBold)
                                Secondary(listOfNotNull(item.text("engine").takeIf { it.isNotEmpty() }, item.text("status").takeIf { it.isNotEmpty() },
                                    item.text("detail").takeIf { it.isNotEmpty() }).joinToString(" · "))
                                item["progress"]?.jsonPrimitive?.doubleOrNull?.let {
                                    LinearProgressIndicator(progress = { (it / 100.0).toFloat().coerceIn(0f, 1f) }, modifier = Modifier.fillMaxWidth())
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

private fun JsonObject.obj(key: String) = this[key] as? JsonObject
private fun JsonObject.arr(key: String) = this[key]?.jsonArray
private fun JsonObject.text(key: String) = this[key]?.jsonPrimitive?.contentOrNull.orEmpty()
private fun JsonObject.int(key: String) = this[key]?.jsonPrimitive?.intOrNull ?: this[key]?.jsonPrimitive?.longOrNull?.toInt()
private fun JsonObject.long(key: String) = this[key]?.jsonPrimitive?.longOrNull ?: this[key]?.jsonPrimitive?.doubleOrNull?.toLong()
private fun JsonObject.flag(key: String) = this[key]?.jsonPrimitive?.booleanOrNull == true || this[key]?.jsonPrimitive?.intOrNull == 1

private fun bytes(context: android.content.Context, value: JsonElement?): String {
    val n = value?.jsonPrimitive?.longOrNull ?: value?.jsonPrimitive?.doubleOrNull?.toLong() ?: return "—"
    return android.text.format.Formatter.formatFileSize(context, n)
}

private fun providerDetail(context: android.content.Context, item: JsonObject): String {
    val role = if ((item.int("priority") ?: 0) == 0) "Primary" else "Backup " + item.int("priority")
    val host = item.text("host")
    val port = item.int("port") ?: 0
    val address = if (host.isEmpty()) "" else host + if (port > 0) ":$port" else ""
    val connections = item.int("connections")?.let { "$it connections" }.orEmpty()
    val failed = (item.int("failed") ?: 0).takeIf { it > 0 }?.let { "$it failed" }
    return listOf(role, address, connections, (item.int("idle") ?: 0).toString() + " idle",
        bytes(context, item["bytes"]) + " · " + (item.int("articles") ?: 0) + " articles", failed)
        .filter { !it.isNullOrEmpty() }.joinToString(" · ")
}

private fun duration(seconds: Long?): String {
    val total = (seconds ?: 0).coerceAtLeast(0)
    val hours = total / 3600
    val minutes = (total % 3600) / 60
    return if (hours > 0) hours.toString() + "h " + minutes + "m" else if (minutes > 0) minutes.toString() + " min" else total.toString() + " sec"
}
