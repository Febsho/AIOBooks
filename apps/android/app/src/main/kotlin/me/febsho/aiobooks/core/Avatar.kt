package me.febsho.aiobooks.core

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.ImageDecoder
import android.net.Uri
import android.util.Base64
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.Dp
import java.io.ByteArrayOutputStream
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import me.febsho.aiobooks.design.FormRow
import me.febsho.aiobooks.kit.avatar

internal fun decodeAvatar(encoded: String): ImageBitmap? = runCatching {
    val bytes = Base64.decode(encoded, Base64.DEFAULT)
    BitmapFactory.decodeByteArray(bytes, 0, bytes.size)?.asImageBitmap()
}.getOrNull()

@Composable
fun AvatarImage(image: ImageBitmap, size: Dp, modifier: Modifier = Modifier) =
    Image(image, null, modifier.size(size).clip(CircleShape), contentScale = ContentScale.Crop)

/** The rows that change the own profile picture. */
@Composable
fun AvatarRows(model: AppModel) {
    val context = LocalContext.current
    val pick = rememberLauncherForActivityResult(ActivityResultContracts.GetContent()) { uri: Uri? ->
        if (uri != null) model.scope.launch {
            try {
                val encoded = withContext(Dispatchers.Default) {
                    val source = ImageDecoder.createSource(context.contentResolver, uri)
                    val full = ImageDecoder.decodeBitmap(source) { decoder, info, _ ->
                        decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
                        decoder.setTargetSampleSize(maxOf(1, minOf(info.size.width, info.size.height) / 384))
                    }
                    val side = minOf(full.width, full.height)
                    val square = Bitmap.createBitmap(full, (full.width - side) / 2, (full.height - side) / 2, side, side)
                    val out = ByteArrayOutputStream()
                    Bitmap.createScaledBitmap(square, 192, 192, true).compress(Bitmap.CompressFormat.JPEG, 82, out)
                    Base64.encodeToString(out.toByteArray(), Base64.NO_WRAP)
                }
                model.showAvatar(model.client.avatar("set", encoded).image)
            } catch (e: CancellationException) { throw e }
            catch (e: Exception) { model.report(e) }
        }
    }
    FormRow("Choose profile picture", onClick = if (model.offline) null else ({ pick.launch("image/*") }))
    if (model.avatar != null) FormRow("Remove profile picture", onClick = {
        model.scope.launch {
            try { model.showAvatar(model.client.avatar("clear").image) }
            catch (e: CancellationException) { throw e }
            catch (e: Exception) { model.report(e) }
        }
    })
}
