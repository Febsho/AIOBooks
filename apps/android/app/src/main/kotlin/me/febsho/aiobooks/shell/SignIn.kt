package me.febsho.aiobooks.shell

import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Dns
import androidx.compose.material.icons.filled.Person
import androidx.compose.material.icons.filled.Lock
import androidx.compose.foundation.background
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.material.icons.Icons
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import me.febsho.aiobooks.core.*
import me.febsho.aiobooks.design.*
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.TextField
import androidx.compose.material3.TextFieldDefaults
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.VisualTransformation

@Composable
private fun Mark() = Oscillate(true, 4f) { lift ->
    Canvas(Modifier.size(100.dp, 100.dp)) {
        val unit = size.height / 100f
        repeat(8) { i ->
            val index = minOf(i, 7 - i)
            val height = listOf(46f, 60f, 78f, 66f)[index] * unit
            val top = (size.height - height) / 2 + (index * 4 + (index - 2) * 1.5f * (1 + lift)) * unit
            drawRoundRect(Brush.verticalGradient(listOf(Color.White, Color(0xffff9962), Color(0xffed5654)), top, top + height),
                Offset(i * 13f * unit, top), Size(9f * unit, height), CornerRadius(5f * unit))
        }
    }
}

/** A row of the grouped sign-in card, without an outline of its own. */
@Composable
private fun CardField(label: String, value: String, secret: Boolean = false, icon: ImageVector,
                      ime: ImeAction, onDone: () -> Unit = {}, onChange: (String) -> Unit) {
    val clear = Color.Transparent
    TextField(value, onChange, Modifier.fillMaxWidth(), placeholder = { Text(label, color = Theme.secondary) },
        singleLine = true, leadingIcon = { Icon(icon, label, tint = Theme.secondary) },
        keyboardActions = KeyboardActions(onDone = { onDone() }),
        visualTransformation = if (secret) PasswordVisualTransformation() else VisualTransformation.None,
        keyboardOptions = KeyboardOptions(autoCorrectEnabled = false, imeAction = ime,
            keyboardType = if (secret) KeyboardType.Password else KeyboardType.Uri),
        colors = TextFieldDefaults.colors(focusedContainerColor = clear, unfocusedContainerColor = clear,
            focusedIndicatorColor = clear, unfocusedIndicatorColor = clear))
}

@Composable
fun SignInView(session: Session) {
    var user by remember(session.suggestedUser) { mutableStateOf(session.suggestedUser) }
    var password by remember { mutableStateOf("") }
    val ready = session.connected && user.isNotBlank() && password.isNotEmpty() && session.server.isNotBlank() && !session.busy
    LivingCanvas(listOf(Color(0xffff9500), Color(0xffff2d55), Color(0xff1a1a20))) {
        val wide = LocalBookWindow.current.wide
        Column(Modifier.align(Alignment.TopCenter).adaptiveWidth(480.dp).fillMaxSize()
            .verticalScroll(rememberScrollState()).systemBarsPadding().imePadding().padding(24.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(16.dp, if (wide) Alignment.CenterVertically else Alignment.Top)) {
            Spacer(Modifier.height(8.dp))
            Mark()
            Text("AIOBooks", style = Theme.bookHeading)
            Text(if (session.connected) "Sign in" else "You’re offline", style = Theme.shelfHeading)
            Secondary(if (session.connected) "Sign in with your AIOBooks account." else "Connect to open AIOBooks for the first time.")
            if (session.profiles.isNotEmpty()) Row(Modifier.horizontalScroll(rememberScrollState()),
                horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                session.profiles.forEach { profile ->
                    GlassContextMenu(listOf(BookAction("Remove from this device", Icons.Default.Delete, destructive = true) {
                        session.forget(profile)
                    }), onClick = { user = profile.username; password = ""; session.switchTo(profile) }) {
                        Column(Modifier.widthIn(min = 64.dp).padding(4.dp),
                            horizontalAlignment = Alignment.CenterHorizontally) {
                            Box(Modifier.size(48.dp).background(Color.White.copy(alpha = .14f), CircleShape),
                                contentAlignment = Alignment.Center) {
                                Text(profile.username.take(1).uppercase(), style = Theme.shelfHeading)
                            }
                            Text(profile.username, style = Theme.caption)
                        }
                    }
                }
            }
            if (session.connected) GlassSurface(Modifier.fillMaxWidth(), RoundedCornerShape(22.dp)) {
                Column(Modifier.padding(horizontal = 4.dp, vertical = 4.dp)) {
                    CardField("Server URL", session.server, icon = Icons.Default.Dns, ime = ImeAction.Next) { session.server = it }
                    HorizontalDivider(Modifier.padding(horizontal = 16.dp), color = Color.White.copy(alpha = .12f))
                    CardField("Username", user, icon = Icons.Default.Person, ime = ImeAction.Next) { user = it }
                    HorizontalDivider(Modifier.padding(horizontal = 16.dp), color = Color.White.copy(alpha = .12f))
                    CardField("Password", password, secret = true, icon = Icons.Default.Lock, ime = ImeAction.Done,
                        onDone = { if (ready) session.authenticate(user.trim(), password) }) { password = it }
                }
            }
            session.message?.let { Text(it, color = if (it == sessionExpiredMessage) Theme.secondary else Theme.destructive) }
            if (session.connected) GlassButton({ session.authenticate(user.trim(), password) }, Modifier.fillMaxWidth(),
                prominent = true, enabled = ready) {
                Box(Modifier.fillMaxWidth().padding(vertical = 5.dp), contentAlignment = Alignment.Center) {
                    if (session.busy) CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp)
                    else Text("Sign in", fontWeight = FontWeight.Bold, color = Color.Black)
                }
            }
        }
    }
}
