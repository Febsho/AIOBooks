package me.febsho.aiobooks.kit

import kotlin.math.*

data class CGRect(val x: Double, val y: Double, val width: Double, val height: Double) {
    constructor(x: Int, y: Int, width: Int, height: Int) : this(x.toDouble(), y.toDouble(), width.toDouble(), height.toDouble())
    val midX get() = x + width / 2
    val midY get() = y + height / 2
    internal fun clipped(w: Int, h: Int): CGRect {
        val l = floor(x).toInt().coerceIn(0, w)
        val t = floor(y).toInt().coerceIn(0, h)
        return CGRect(l, t, ceil(x + width).toInt().coerceIn(l, w) - l, ceil(y + height).toInt().coerceIn(t, h) - t)
    }
}

data class ComicPanel(val x: Double, val y: Double, val width: Double, val height: Double) {
    fun crop(width: Int, height: Int) =
        CGRect(x * width, y * height, this.width * width, this.height * height).clipped(width, height)
}

object PanelEditing {
    fun ordered(boxes: List<CGRect>, rtl: Boolean): List<Int> = buildList {
        val rest = boxes.indices.sortedBy { boxes[it].y }
        var start = 0
        while (start < rest.size) {
            var end = start + 1
            while (end < rest.size && boxes[rest[end]].y <= boxes[rest[start]].midY) end++
            addAll(rest.subList(start, end).sortedBy { if (rtl) -boxes[it].midX else boxes[it].midX })
            start = end
        }
    }

    fun empty(rgba: ByteArray, width: Int, boxes: List<CGRect>) {
        if (width <= 0 || width > rgba.size / 4 || rgba.size % (4 * width) != 0) return
        val h = rgba.size / (4 * width)
        fun component(i: Int, channel: Int) = rgba[4 * i + channel].toInt() and 255
        fun brightness(i: Int) = component(i, 0) + component(i, 1) + component(i, 2)
        for (rect in boxes.take(200)) {
            val box = rect.clipped(width, h)
            val area = (box.width * box.height).toInt()
            if (area !in 1..2_000_000) continue
            val l = box.x.toInt()
            val r = l + box.width.toInt()
            val t = box.y.toInt()
            val b = t + box.height.toInt()
            val samples = buildList {
                for (x in l until r) { add(t * width + x); add((b - 1) * width + x) }
                for (y in t until b) { add(y * width + l); add(y * width + r - 1) }
            }.sortedBy(::brightness)
            val seed = samples[samples.size * 2 / 3]
            val color = IntArray(4) { component(seed, it) }
            fun light(i: Int) = (0..2).all { abs(component(i, it) - color[it]) <= 28 }
            fun paint(i: Int) { for (c in 0..3) rgba[4 * i + c] = color[c].toByte() }
            val pad = minOf(256, minOf(r - l, b - t) * 4)
            val limit = minOf(350000, area * 24)
            val queue = mutableListOf(seed)
            val seen = hashSetOf(seed)
            var closed = brightness(seed) >= 540
            var head = 0
            while (closed && head < queue.size) {
                val i = queue[head++]
                val x = i % width
                val y = i / width
                if (x <= maxOf(0, l - pad) || x + 1 >= minOf(width, r + pad) ||
                    y <= maxOf(0, t - pad) || y + 1 >= minOf(h, b + pad) || queue.size >= limit) {
                    closed = false
                    break
                }
                for (j in intArrayOf(i - 1, i + 1, i - width, i + width)) if (light(j) && seen.add(j)) queue += j
            }
            if (closed) queue.forEach(::paint)
            for (y in t until b) for (x in l until r) paint(y * width + x)
        }
    }
}

object PanelDetector {
    fun panels(pixels: IntArray, width: Int, height: Int, rtl: Boolean): List<ComicPanel> {
        if (width !in 64..1024 || height !in 64..1024 || pixels.size != width * height) return emptyList()
        return panels(ByteArray(pixels.size) {
            val rgb = pixels[it]
            (((rgb shr 16 and 255) * 299 + (rgb shr 8 and 255) * 587 + (rgb and 255) * 114 + 500) / 1000).toByte()
        }, width, height, rtl)
    }

    private fun bounds(lines: IntArray, length: Int): IntRange {
        val first = lines.indexOfFirst { it * 100 > length }
        return if (first < 0) IntRange.EMPTY else first..lines.indexOfLast { it * 100 > length }
    }
    private fun split(lines: IntArray, range: IntRange, length: Int): Int? {
        var run = 0
        val minimum = maxOf(2, lines.size / 120)
        for (i in range) {
            run = if (lines[i] * 200 <= length) run + 1 else 0
            if (run == minimum) return i
        }
        return null
    }
    fun panels(pixels: ByteArray, width: Int, height: Int, rtl: Boolean): List<ComicPanel> {
        if (width !in 64..1024 || height !in 64..1024 || pixels.size != width * height) return emptyList()
        val result = mutableListOf<ComicPanel>()
        fun ink(x: Int, y: Int) = (pixels[y * width + x].toInt() and 255) < 235
        fun dark(xs: IntRange, ys: IntRange): Boolean {
            var n = 0
            for (y in ys) for (x in xs) if (ink(x, y)) n++
            return n * 5 >= xs.count() * ys.count() * 4
        }
        fun scan(xs: IntRange, ys: IntRange, depth: Int): Boolean {
            if (depth >= 8 || result.size >= 16) return false
            val rows = IntArray(height)
            val columns = IntArray(width)
            var count = 0
            for (y in ys) for (x in xs) if (ink(x, y)) {
                columns[x]++
                rows[y]++
                count++
            }
            val x = bounds(columns, ys.count())
            val y = bounds(rows, xs.count())
            if (x.count() < width / 8 || y.count() < height / 10 || count * 50 < x.count() * y.count()) return true
            split(rows, y, x.count())?.let {
                return scan(x, y.first until it, depth + 1) && scan(x, it..y.last, depth + 1)
            }
            split(columns, x, y.count())?.let {
                val left = x.first until it
                val right = it..x.last
                return scan(if (rtl) right else left, y, depth + 1) && scan(if (rtl) left else right, y, depth + 1)
            }
            var a = x
            var b = y
            while (a.count() > width / 4 && b.count() > height / 4 &&
                dark(a, b.first..b.first) && dark(a, b.last..b.last) &&
                dark(a.first..a.first, b) && dark(a.last..a.last, b)) {
                a = a.first + 1 until a.last
                b = b.first + 1 until b.last
            }
            if (a != x) {
                val size = result.size
                if (scan(a, b, depth + 1) && result.size >= size + 2) return true
                result.subList(size, result.size).clear()
            }
            result += ComicPanel(x.first.toDouble() / width, y.first.toDouble() / height,
                x.count().toDouble() / width, y.count().toDouble() / height)
            return true
        }
        return if (scan(0 until width, 0 until height, 0) && result.size >= 2) result else emptyList()
    }
}
