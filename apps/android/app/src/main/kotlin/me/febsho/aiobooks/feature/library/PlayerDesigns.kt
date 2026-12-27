package me.febsho.aiobooks.feature.library

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import me.febsho.aiobooks.core.AppModel
import me.febsho.aiobooks.core.Cover
import me.febsho.aiobooks.design.*
import me.febsho.aiobooks.kit.LibraryItem

/** How the audiobook player looks. The names match the web app, so the setting carries over. */
val playerDesigns = listOf("classic" to "Classic", "spotify" to "Spotify", "vinyl" to "Vinyl",
    "cd" to "Spinning CD", "cassette" to "Cassette", "minimal" to "Minimal")

/** An angle that advances while audio plays and stays where it is on a pause. */
@Composable
private fun spin(playing: Boolean, secondsPerTurn: Int): State<Float> {
    val angle = remember { Animatable(0f) }
    val calm = LocalReducedMotion.current
    LaunchedEffect(playing, calm) {
        while (playing && !calm) {
            angle.snapTo(angle.value % 360)
            angle.animateTo(angle.value + 360, tween(secondsPerTurn * 1000, easing = LinearEasing))
        }
    }
    return angle.asState()
}

/** The middle of the cover, cut to a circle. */
@Composable
private fun Label(model: AppModel, item: LibraryItem, side: Dp) {
    Box(Modifier.size(side).clip(CircleShape)) {
        model.Cover(item.cover, item.title, item.author, item.kind, Modifier.fillMaxSize(), ratio = 1f, pixelLimit = 800)
    }
}

@Composable
fun SpinningArtwork(model: AppModel, item: LibraryItem, design: String, playing: Boolean, width: Dp) {
    val angle = spin(playing, if (design == "vinyl") 6 else 4)
    Box(Modifier.size(width).graphicsLayerRotation(angle), contentAlignment = Alignment.Center) {
        if (design == "vinyl") {
            Canvas(Modifier.fillMaxSize()) {
                drawCircle(Color(0xff0a0a0a))
                for (ring in 0 until 9) drawCircle(Color.White.copy(alpha = if (ring % 3 == 0) .16f else .07f),
                    size.minDimension * (.48f - .026f * ring), style = Stroke(1.dp.toPx()))
                // The light catches two sides of the record, which also shows that it turns.
                drawCircle(Brush.sweepGradient(listOf(Color.Transparent, Color.White.copy(alpha = .14f),
                    Color.Transparent, Color.Transparent, Color.White.copy(alpha = .14f), Color.Transparent,
                    Color.Transparent)))
            }
            Label(model, item, width * .48f)
            Box(Modifier.size(width * .04f).background(Color(0xff1f1f1f), CircleShape))
        } else {
            Label(model, item, width)
            Canvas(Modifier.fillMaxSize()) {
                drawCircle(Brush.sweepGradient(listOf(Color(0xffff6b9d), Color(0xffffd60a), Color(0xff7bf1a8),
                    Color(0xff4cc9f0), Color(0xffc77dff), Color(0xffff6b9d))), alpha = .24f, blendMode = BlendMode.Screen)
                drawCircle(Color.White.copy(alpha = .5f), style = Stroke(2.dp.toPx()))
                drawCircle(Color.White.copy(alpha = .35f), size.minDimension * .12f)
                drawCircle(Color(0xff1a1a1a), size.minDimension * .065f)
                drawCircle(Color.White.copy(alpha = .6f), size.minDimension * .065f, style = Stroke(1.dp.toPx()))
            }
        }
    }
}

/** Rotates in the draw phase, so a turning disc does not recompose the player. */
private fun Modifier.graphicsLayerRotation(angle: State<Float>) = graphicsLayer { rotationZ = angle.value }

@Composable
private fun Reel(playing: Boolean, size: Dp) {
    val angle = spin(playing, 3)
    Canvas(Modifier.size(size).graphicsLayerRotation(angle)) {
        drawCircle(Color.White.copy(alpha = .9f))
        val reach = this.size.minDimension * .44f
        for (spoke in 0 until 3) {
            val turn = Math.toRadians(spoke * 60.0)
            val end = Offset((kotlin.math.cos(turn) * reach).toFloat(), (kotlin.math.sin(turn) * reach).toFloat())
            drawLine(Color(0xff1c1c1c), center - end, center + end, strokeWidth = this.size.minDimension * .14f,
                cap = StrokeCap.Round)
        }
        drawCircle(Color(0xff1c1c1c), this.size.minDimension * .15f)
    }
}

@Composable
fun CassetteArtwork(model: AppModel, item: LibraryItem, playing: Boolean, width: Dp) {
    val shape = RoundedCornerShape(width * .05f)
    Column(Modifier.width(width).clip(shape).background(Color(0xff1c1c1c))
        .border(1.5.dp, Color.White.copy(alpha = .22f), shape).padding(width * .06f),
        verticalArrangement = Arrangement.spacedBy(width * .035f), horizontalAlignment = Alignment.CenterHorizontally) {
        Box(Modifier.fillMaxWidth().height(width * .24f).clip(RoundedCornerShape(8.dp))) {
            model.Cover(item.cover, item.title, item.author, item.kind, Modifier.fillMaxSize(), ratio = 2f, pixelLimit = 800)
        }
        Row(Modifier.padding(horizontal = width * .04f), verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Reel(playing, width * .17f)
            Box(Modifier.weight(1f).height(width * .1f).background(Color(0xff0a0a0a), CircleShape))
            Reel(playing, width * .17f)
        }
        Text(item.title, color = Color.White.copy(alpha = .8f), style = Theme.caption, maxLines = 1,
            overflow = TextOverflow.Ellipsis)
    }
}
