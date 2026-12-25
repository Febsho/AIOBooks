package me.febsho.aiobooks.feature.settings

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.*
import me.febsho.aiobooks.core.*
import me.febsho.aiobooks.design.*
import me.febsho.aiobooks.kit.*
import me.febsho.aiobooks.shell.*

/** Tracker accounts of the session and forwarding of progress to them. */
class TrackingController {
    var overview by mutableStateOf<TrackingOverview?>(null)
    private val sent = mutableMapOf<String, Pair<Int, Boolean>>()
    private val pending = mutableMapOf<String, kotlinx.coroutines.Job>()

    suspend fun run(model: AppModel) {
        if (model.offline) return
        try { overview = model.client.trackingStatus() }
        catch (e: CancellationException) { throw e } catch (e: Exception) { model.expired(e) }
    }

    fun sync(item: LibraryItem, position: Position, model: AppModel) {
        if (!model.active || position.reset == true || overview?.accounts.isNullOrEmpty()) return
        val done = position.done.coerceIn(0.0, 1.0)
        val stamp = (done * 50).toInt() to (position.fileDone == true)
        if (sent[item.id] == stamp) return
        sent[item.id] = stamp
        pending[item.id]?.cancel()
        pending[item.id] = model.scope.launch {
            delay(6000)
            try {
                overview = model.client.syncTracking(item.id, item.title, item.author, item.kind,
                    item.files.getOrNull(position.file)?.name, item.files.size, done, position.fileDone)
            } catch (e: CancellationException) { throw e }
            catch (e: Exception) { sent.remove(item.id); model.expired(e) }
        }
    }
}

internal val FieldShape = androidx.compose.foundation.shape.RoundedCornerShape(14.dp)

/** A soft filled field like the grouped iOS forms, without outline or underline. */
@Composable
internal fun fieldColors() = TextFieldDefaults.colors(
    focusedContainerColor = Color.White.copy(alpha = .1f), unfocusedContainerColor = Color.White.copy(alpha = .06f),
    disabledContainerColor = Color.White.copy(alpha = .03f), focusedIndicatorColor = Color.Transparent,
    unfocusedIndicatorColor = Color.Transparent, disabledIndicatorColor = Color.Transparent)

@Composable
fun Field(label: String, value: String, secret: Boolean = false, number: Boolean = false,
    icon: ImageVector? = null, ime: ImeAction = ImeAction.Default, onDone: (() -> Unit)? = null, onChange: (String) -> Unit) {
    TextField(value, onChange, Modifier.fillMaxWidth(), label = { Text(label) }, singleLine = true,
        shape = FieldShape, colors = fieldColors(),
        leadingIcon = icon?.let { image -> { Icon(image, null) } },
        keyboardActions = KeyboardActions(onDone = onDone?.let { action -> { action() } }),
        visualTransformation = if (secret) PasswordVisualTransformation() else VisualTransformation.None,
        keyboardOptions = KeyboardOptions(autoCorrectEnabled = false, imeAction = ime,
            keyboardType = if (number) KeyboardType.Number else if (secret) KeyboardType.Password else KeyboardType.Text))
}

@Composable
fun ProfilesView(model: AppModel, insets: PaddingValues, management: Boolean = false) {
    var accounts by remember { mutableStateOf<ServerAccounts?>(null) }
    var name by remember { mutableStateOf(model.username) }
    var current by remember { mutableStateOf("") }
    var password by remember { mutableStateOf("") }
    var editing by remember { mutableStateOf<String?>(null) }
    var message by remember { mutableStateOf<String?>(null) }
    var busy by remember { mutableStateOf(false) }
    val online = !model.offline && !model.needsSignIn
    fun update(block: suspend () -> ServerAccounts) {
        if (busy || !online) return
        busy = true
        message = null
        model.scope.launch {
            try { accounts = block() }
            catch (e: CancellationException) { throw e }
            catch (e: Exception) { if (!model.expired(e)) message = errorMessage(e) }
            finally { busy = false }
        }
    }

    LaunchedEffect(online) { if (online) update { model.client.accounts() } }
    val snapshot = accounts
    Page(insets, horizontal = 0) {
        if (!management) item {
            FormSection(header = "Signed in") {
                FormRow(model.username, icon = Icons.Default.Person, subtitle = model.profile.server, chevron = false)
                FormRow("Change username", onClick = { name = model.username; editing = "username" })
                FormRow("Change password", onClick = { editing = "password" })
                AvatarRows(model)
                if (online && snapshot?.host == true) {
                    FormRow("Server users", subtitle = "${snapshot.pending.size} pending requests",
                        onClick = { model.router.push(Route.serverUsers) })
                    FormRow("Seeding", subtitle = "Torrents on your server",
                        onClick = { model.router.push(Route.Page("Seeding") { SeedingView(model, it) }) })
                }
                FormRow("Sign out", icon = Icons.Default.Logout, divider = false, onClick = model::signOut)
            }
        }
        if (management && online && snapshot?.host == true) {
            item {
                FormSection(header = "Pending requests") {
                    if (snapshot.pending.isEmpty()) FormRow("No pending requests", chevron = false)
                    snapshot.pending.forEach { request ->
                        FormRow(request.name, chevron = false) {
                            Row(horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                                GlassIconButton(Icons.Default.Check, "Approve ${request.name}", {
                                    update { model.client.reviewRegistration(request.name, true) }
                                })
                                GlassIconButton(Icons.Default.Close, "Reject ${request.name}", {
                                    update { model.client.reviewRegistration(request.name, false) }
                                })
                            }
                        }
                    }
                }
            }
            val guests = snapshot.profiles.filterNot { it.host }
            if (guests.isEmpty()) item {
                FormSection(header = "Accounts") { FormRow("No guest accounts", chevron = false) }
            }
            items(guests.size) { index ->
                val profile = guests[index]
                FormSection(header = profile.name) {
                    FormRow("Admin", chevron = false) {
                        Switch(profile.admin, { admin ->
                            update { model.client.setAdmin(profile.name, admin) }
                        }, enabled = !busy)
                    }
                    if (!profile.admin) FormRow("Uses the host's connections", chevron = false) {
                        Switch(profile.shared, { shared ->
                            update { model.client.shareConnections(profile.name, shared) }
                        }, enabled = !busy)
                    }
                }
            }
            snapshot.status?.let { status ->
                item {
                    fun size(bytes: Long) = android.text.format.Formatter.formatFileSize(model.app, bytes)
                    FormSection(header = "Server") {
                        status.disks.forEach {
                            FormRow(it.name.ifEmpty { "Storage" }, subtitle = "${size(it.free)} free of ${size(it.total)}", chevron = false)
                        }
                        status.memory?.let {
                            FormRow("Memory", subtitle = "${size(it.used)} used of ${size(it.total)}", chevron = false)
                        }
                        status.load?.let {
                            FormRow("Processor load", subtitle = "%.2f on %d cores".format(it, status.cpus), chevron = false)
                        }
                        status.uptime?.let {
                            FormRow("Running for", subtitle = "${it / 86400} days ${it % 86400 / 3600} h", chevron = false)
                        }
                    }
                }
            }
        }
        item {
            when {
                message != null -> Secondary(message.orEmpty(), Modifier.padding(horizontal = 16.dp))
                !online -> Secondary("Connect and sign in to change account settings.", Modifier.padding(horizontal = 16.dp))
                busy && editing == null -> LoadingView()
            }
        }
    }
    editing?.let { field ->
        fun dismiss() {
            if (!busy) { editing = null; current = ""; password = ""; message = null }
        }
        BookSheet(::dismiss) {
            Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Heading(if (field == "username") "Change username" else "Change password")
                Field("Current password", current, secret = true) { current = it }
                if (field == "username") Field("New username", name) { name = it }
                else Field("New password (8–200 characters)", password, secret = true) { password = it }
                message?.let { Secondary(it) }
                if (!online) Secondary("Connect and sign in to make changes.")
                GlassButton({
                    update {
                        val result = if (field == "username") {
                            model.client.renameAccount(name.trim(), current).also {
                                model.session.updateUsername(model, it.me)
                            }
                        } else model.client.changePassword(current, password)
                        current = ""
                        password = ""
                        editing = null
                        message = if (field == "username") "Username updated." else "Password updated."
                        result
                    }
                }, prominent = true, enabled = online && !busy && current.isNotEmpty() &&
                    (if (field == "username") name.isNotBlank() else password.length in 8..200)) { Text("Save") }
            }
        }
    }
}
