package me.febsho.aiobooks.widget

import android.content.Context
import android.content.Intent
import android.graphics.BitmapFactory
import android.net.Uri
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.glance.*
import androidx.glance.action.clickable
import androidx.glance.appwidget.*
import androidx.glance.appwidget.action.actionStartActivity
import androidx.glance.layout.*
import androidx.glance.text.*
import androidx.glance.unit.ColorProvider
import me.febsho.aiobooks.core.ContinueSnapshot

class ContinueWidget : GlanceAppWidget() {
    override val sizeMode = SizeMode.Exact

    override suspend fun provideGlance(context: Context, id: GlanceId) {
        val books = ContinueSnapshot.read(context)
        val art = books.associate { book -> book.token to book.cover(context)?.let { BitmapFactory.decodeFile(it.path) } }
        provideContent {
            val count = ((LocalSize.current.height.value - 24) / 72).toInt().coerceIn(1, 4)
            Column(GlanceModifier.fillMaxSize().background(Color(0xff17171c)).cornerRadius(28.dp).padding(14.dp)) {
                Text("Continue", style = TextStyle(ColorProvider(Color(0xfff7bd83)), 13.sp, FontWeight.Bold))
                if (books.isEmpty()) Text("Nothing to continue yet.", style = TextStyle(ColorProvider(Color.White), 13.sp))
                books.take(count).forEach { book ->
                    val open = Intent(Intent.ACTION_VIEW, Uri.parse(book.url)).setPackage(context.packageName)
                    Row(GlanceModifier.fillMaxWidth().padding(top = 8.dp).clickable(actionStartActivity(open)),
                        verticalAlignment = Alignment.CenterVertically) {
                        art[book.token]?.let {
                            Image(ImageProvider(it), book.title, GlanceModifier.size(44.dp, 58.dp).cornerRadius(8.dp))
                        }
                        Column(GlanceModifier.padding(start = 10.dp)) {
                            Text(book.title, maxLines = 1, style = TextStyle(ColorProvider(Color.White), 14.sp, FontWeight.Medium))
                            Text(listOfNotNull("${book.percent} %", book.remaining).joinToString(" · "), maxLines = 1,
                                style = TextStyle(ColorProvider(Color(0xffaaaab2)), 12.sp))
                        }
                    }
                }
            }
        }
    }
}

class ContinueWidgetReceiver : GlanceAppWidgetReceiver() {
    override val glanceAppWidget: GlanceAppWidget = ContinueWidget()
}
