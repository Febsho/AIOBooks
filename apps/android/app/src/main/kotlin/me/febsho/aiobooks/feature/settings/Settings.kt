package me.febsho.aiobooks.feature.settings

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.lazy.items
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

private fun AppModel.act(status: (String?) -> Unit, block: suspend () -> Unit) = scope.launch {
    status(null)
    try { block() }
    catch (e: CancellationException) { throw e }
    catch (e: Exception) { if (!expired(e)) status(errorMessage(e)) }
}

@Composable
fun ProfilesView(model: AppModel, insets: PaddingValues) {
    val session = model.session
    var accounts by remember { mutableStateOf<List<String>>(emptyList()) }
    var name by remember { mutableStateOf("") }
    var password by remember { mutableStateOf("") }
    var message by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(Unit) { if (!model.offline) model.act({ message = it }) { accounts = model.client.accounts().users } }
    Page(insets, horizontal = 0) {
        item {
            FormSection(header = "On this device",
                footer = "Each profile has its own positions, history and downloads. The library is shared. Swiping removes a profile from this device only.") {
                session.profiles.forEach { profile ->
                    val current = profile == session.current
                    SwipeActions(if (current) emptyList() else listOf(BookAction("Remove", destructive = true) { session.forget(profile) })) {
                        FormRow(profile.username, icon = Icons.Default.Person, subtitle = profile.server,
                            chevron = false, onClick = { session.switchTo(profile) }) {
                            if (current) Icon(Icons.Default.Check, "Selected")
                        }
                    }
                }
                FormRow("Sign in to another account", icon = Icons.Default.Key, divider = false, onClick = { session.addProfile() })
            }
        }
        val others = accounts.filter { account -> session.profiles.none { it.username == account && it.server == model.profile.server } }
        if (others.isNotEmpty()) item {
            FormSection(header = "Also on the server") {
                others.forEach { FormRow(it, onClick = { session.switchTo(Profile(model.profile.server, it)) }) }
            }
        }
        item {
            FormSection(header = "New profile", footer = "Creates an account on ${android.net.Uri.parse(model.profile.server).host ?: model.profile.server}. It also works in the web app.") {
                Column(Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Field("Name", name) { name = it }
                    Field("Password (8+ characters)", password, secret = true) { password = it }
                    GlassButton({
                        val created = name.trim()
                        model.act({ message = it }) {
                            accounts = session.createProfile(created, password).users
                            name = ""
                            password = ""
                            message = "Profile “$created” created."
                        }
                    }, prominent = true, enabled = name.isNotBlank() && password.length >= 8 && !model.offline) { Text("Create profile") }
                    message?.let { Text(it) }
                }
            }
        }
    }
}
