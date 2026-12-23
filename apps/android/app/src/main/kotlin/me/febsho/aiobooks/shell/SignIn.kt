package me.febsho.aiobooks.shell

import androidx.compose.material.icons.filled.Delete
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
import me.febsho.aiobooks.feature.settings.Field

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

@Composable
fun SignInView(session: Session) {
    var user by remember(session.suggestedUser) { mutableStateOf(session.suggestedUser) }
    var password by remember { mutableStateOf("") }
    val ready = user.isNotBlank() && password.isNotEmpty() && session.server.isNotBlank() && !session.busy
    LivingCanvas(listOf(Color(0xffff9500), Color(0xffff2d55), Color(0xff1a1a20))) {
        Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).systemBarsPadding().imePadding().padding(24.dp),
            horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(18.dp)) {
            Spacer(Modifier.height(32.dp))
            Mark()
            Text("AIOBooks", style = Theme.bookHeading)
            Text("Sign in", style = Theme.shelfHeading)
            Secondary("Sign in with your AIOBooks account.")
            if (session.profiles.isNotEmpty()) Row(Modifier.horizontalScroll(rememberScrollState()),
                horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                session.profiles.forEach { profile ->
                    GlassContextMenu(listOf(BookAction("Remove from this device", Icons.Default.Delete, destructive = true) {
                        session.forget(profile)
                    }), onClick = { user = profile.username; password = ""; session.switchTo(profile) }) {
                        GlassSurface { Text(profile.username, Modifier.padding(horizontal = 16.dp, vertical = 9.dp)) }
                    }
                }
            }
            Field("Server URL", session.server) { session.server = it }
            Field("Username", user) { user = it }
            Field("Password", password, secret = true) { password = it }
            session.message?.let { Text(it, color = Theme.destructive) }
            GlassButton({ session.authenticate(user.trim(), password) }, Modifier.fillMaxWidth(),
                prominent = true, enabled = ready) {
                Box(Modifier.fillMaxWidth().padding(vertical = 5.dp), contentAlignment = Alignment.Center) {
                    if (session.busy) CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp)
                    else Text("Sign in", fontWeight = FontWeight.Bold, color = Color.Black)
                }
            }
        }
    }
}
