package me.febsho.aiobooks.kit

import java.util.Base64
import kotlin.math.ceil
import kotlin.math.roundToInt

val ReaderPage.inlineImage: ByteArray? get() {
    val comma = image.indexOf(',')
    if (!image.startsWith("data:image/") || comma < 0 || !image.take(comma).endsWith(";base64")) return null
    val encoded = image.substring(comma + 1)
    if (encoded.length % 4 != 0) return null
    return runCatching { Base64.getDecoder().decode(encoded) }.getOrNull()
}

object ReaderProgress {
    fun resumeFile(mark: Position, files: Int): Int {
        if (files <= 0 || mark.reset == true) return 0
        if (mark.value?.isFinite() == true) return if (mark.file in 0 until files) mark.file else 0
        return maxOf(0, ceil(mark.done.fraction() * files).toInt() - 1)
    }
    fun resumePage(mark: Position, file: Int, files: Int, count: Int): Int {
        if (count <= 0 || mark.reset == true) return 0
        if (mark.value?.isFinite() == true && (mark.count == null || mark.count == 0 || mark.count == count))
            return mark.value.toInt().coerceIn(0, count - 1)
        val inside = (mark.done.fraction() * files - file).fraction()
        return maxOf(0, (inside * count).roundToInt() - 1)
    }
    fun position(file: Int, files: Int, page: Int, count: Int, viewed: Int = 1): Position {
        val inside = ((page.toDouble() + maxOf(1, viewed)) / maxOf(1, count)).fraction()
        return Position(done = ((file + inside) / maxOf(1, files)).fraction(), file = file,
            fileDone = inside >= 0.95, value = page.toDouble(), count = count)
    }
}

object RecapSource {
    const val byteLimit = 18_000
    fun pages(through: Int) = if (through < 0) emptyList() else (through downTo maxOf(0, through - 23)).toList()
    fun chunks(newestFirst: List<String>): List<String> = buildList {
        val bytes = newestFirst.asReversed().joinToString("\n").encodeToByteArray()
        fun boundary(index: Int) = index < bytes.size && (bytes[index].toInt() and 192) == 128
        var start = maxOf(0, bytes.size - byteLimit)
        while (boundary(start)) start++
        while (start < bytes.size) {
            var end = minOf(bytes.size, start + 3000)
            while (boundary(end)) end--
            add(bytes.decodeToString(start, end))
            start = end
        }
    }
}
