package me.febsho.aiobooks.kit

import kotlin.test.*

class ReaderFeatureTests {
    @Test fun comicRowsAndDirection() {
        val image = ByteArray(40000) { -1 }
        for (y in 10 until 190) if (y !in 90 until 100)
            for (x in 10 until 190) if (y >= 100 || x !in 80 until 90) image[y * 200 + x] = 30
        val left = PanelDetector.panels(image, 200, 200, false)
        val right = PanelDetector.panels(image, 200, 200, true)
        assertEquals(listOf(0.05, 0.45, 0.05), left.map { it.x })
        assertEquals(listOf(0.45, 0.05, 0.05), right.map { it.x })
        assertEquals(listOf(0.05, 0.05, 0.5), right.map { it.y })
        val argb = IntArray(image.size) { -0x1000000 or ((image[it].toInt() and 255) * 0x10101) }
        assertEquals(left, PanelDetector.panels(argb, 200, 200, false))
    }

    @Test fun uncertainPanels() {
        for (shade in listOf(0, 255)) {
            val image = ByteArray(10000) { shade.toByte() }
            assertTrue(PanelDetector.panels(image, 100, 100, false).isEmpty())
            image.fill(-1, 500, 900)
            assertTrue(PanelDetector.panels(image, 100, 100, true).isEmpty())
        }
    }

    @Test fun recapBoundaryAndBudget() {
        assertEquals(listOf(1, 0), RecapSource.pages(1))
        assertEquals((80 downTo 57).toList(), RecapSource.pages(80))
        val chunks = RecapSource.chunks(listOf("end", "本".repeat(7000), "old"))
        assertTrue(chunks.all { it.byteCount <= 3000 })
        assertTrue(chunks.joinToString("").endsWith("本\nend"))
        assertFalse("old" in chunks.joinToString(""))
    }

    @Test fun panelsInsideAPageFrameWithTitleAndPageNumber() {
        val pixels = ByteArray(300 * 400) { 240.toByte() }
        fun fill(x: Int, y: Int, w: Int, h: Int) {
            for (row in y until y + h) pixels.fill(0, row * 300 + x, row * 300 + x + w)
        }
        fun box(x: Int, y: Int, w: Int, h: Int) {
            fill(x, y, w, 2)
            fill(x, y + h - 2, w, 2)
            fill(x, y, 2, h)
            fill(x + w - 2, y, 2, h)
        }
        box(15, 15, 270, 370)
        fill(30, 25, 80, 8)
        for (top in listOf(50, 150, 250)) box(30, top, 240, 80)
        fill(30, 365, 30, 6)
        val panels = PanelDetector.panels(pixels, 300, 400, false)
        assertEquals(3, panels.size)
        assertEquals(panels.map { it.y }.sorted(), panels.map { it.y })
    }
}
