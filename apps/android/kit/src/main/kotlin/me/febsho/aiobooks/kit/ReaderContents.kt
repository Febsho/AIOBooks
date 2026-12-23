package me.febsho.aiobooks.kit

import java.text.Normalizer
import java.util.zip.Inflater
import javax.xml.parsers.SAXParserFactory
import kotlinx.coroutines.*
import org.xml.sax.Attributes
import org.xml.sax.InputSource
import org.xml.sax.helpers.DefaultHandler

class ReaderContents {
    var starts: Map<Int, String> = emptyMap()
    var titles: Set<String> = emptySet()

    fun heading(text: String): String? =
        text.take(400).splitToSequence(Regex("""\r\n|[\n\r\u000B\u000C\u0085\u2028\u2029]"""))
            .filter { it.isNotEmpty() }.take(4).map { it.trim() }.firstOrNull {
                it.isNotEmpty() && it.characterCount() <= 100 && (it.lowercase() in titles || headingPattern.containsMatchIn(it))
            }

    fun comic(paths: List<String>, count: Int) {
        val pages = paths.filter {
            !it.startsWith("__MACOSX/") && !it.substringAfterLast('/').startsWith('.') &&
                it.substringAfterLast('.', "").lowercase() in listOf("jpg", "jpeg", "png", "webp")
        }.sortedWith(naturalOrder)
        if (pages.size != count) return
        val changes = starts.toMutableMap()
        var previous = ""
        for ((index, path) in pages.withIndex()) {
            val parent = path.substringBeforeLast('/', "")
            val label = fileChapter(path.substringAfterLast('/')) ?: parent.substringAfterLast('/')
            val key = "$parent/$label"
            if (label.isNotEmpty() && key != previous) changes[index] = label
            previous = key
        }
        starts = changes
    }

    companion object {
        private val headingPattern = Regex("""(?i)^(?:(?:chapter|part|book|volume|kapitel|teil|chapitre|cap[ií]tulo|ch\.)\s+(?:\d+|[ivxlcdm]+|one|two|three|four|five|six|seven|eight|nine|ten)\b|prologue$|epilogue$|第.{1,8}[章話巻])""")
        private val filePattern = Regex("""(?i)(?:^|[ _.-])(?:c|ch|chapter|kapitel|vol)\.?[ _-]*\d+(?:\.\d+)?""")
        fun fileChapter(name: String) = filePattern.find(name)?.value?.trim(' ', '.', '_', '-')

        private val naturalOrder = Comparator<String> { first, second ->
            val a = Normalizer.normalize(first, Normalizer.Form.NFKC).lowercase()
            val b = Normalizer.normalize(second, Normalizer.Form.NFKC).lowercase()
            var i = 0
            var j = 0
            while (i < a.length && j < b.length) {
                if (a[i] in '0'..'9' && b[j] in '0'..'9') {
                    val l = i
                    val r = j
                    while (i < a.length && a[i] in '0'..'9') i++
                    while (j < b.length && b[j] in '0'..'9') j++
                    val x = a.substring(l, i).trimStart('0')
                    val y = b.substring(r, j).trimStart('0')
                    if (x.length != y.length) return@Comparator x.length - y.length
                    if (x != y) return@Comparator x.compareTo(y)
                } else {
                    val diff = a[i++] - b[j++]
                    if (diff != 0) return@Comparator diff
                }
            }
            (a.length - i) - (b.length - j)
        }

        suspend fun archive(client: AIOBooksClient, path: String, comic: Boolean, count: Int) =
            archive(comic, count) { range ->
                currentCoroutineContext().ensureActive()
                client.resource(path, range = "bytes=$range").data
            }

        private fun ByteArray.number(start: Int, size: Int): Long {
            if (start < 0 || start > this.size - size) throw ClientError.invalidResponse
            var value = 0L
            for (i in start + size - 1 downTo start) value = value * 256 + (this[i].toInt() and 255)
            return value
        }

        suspend fun archive(comic: Boolean, count: Int, read: suspend (String) -> ByteArray): ReaderContents {
            val result = ReaderContents()
            val tail = read("-65557")
            val end = (tail.size - 4 downTo 0).firstOrNull { tail.number(it, 4) == 0x06054b50L } ?: return result
            val length = tail.number(end + 12, 4)
            val offset = tail.number(end + 16, 4)
            if (length !in 1L..8_000_000L) return result
            val dir = read("$offset-${offset + length - 1}")
            val paths = mutableListOf<String>()
            val entries = mutableMapOf<String, Int>()
            var i = 0
            while (i < dir.size && paths.size <= 110000) {
                if (dir.number(i, 4) != 0x02014b50L) return result
                val next = i + 46 + dir.number(i + 28, 2).toInt()
                if (next > dir.size) return result
                val name = dir.decodeToString(i + 46, next)
                paths += name
                val base = name.substringAfterLast('/').lowercase()
                if (if (comic) base == "comicinfo.xml" else base.substringAfterLast('.', "") in
                    listOf("opf", "xhtml", "html", "ncx")) entries[base] = i
                i = next + dir.number(i + 30, 2).toInt() + dir.number(i + 32, 2).toInt()
            }
            if (comic) result.comic(paths, count)
            suspend fun parse(p: Int): NavigationXML? {
                val start = dir.number(p + 42, 4)
                val size = dir.number(p + 20, 4).toInt()
                val raw = dir.number(p + 24, 4).toInt()
                val method = dir.number(p + 10, 2)
                if (size !in 1..1000000 || raw !in 1..2000000) return null
                val header = read("$start-${start + 29}")
                val dataStart = start + 30 + header.number(26, 2) + header.number(28, 2)
                val data = read("$dataStart-${dataStart + size - 1}")
                if (data.size != size) return null
                return runCatching {
                    val xml = if (method == 8L) {
                        val inflater = Inflater(true)
                        try {
                            inflater.setInput(data)
                            ByteArray(raw).also { if (inflater.inflate(it) != raw) return null }
                        } finally { inflater.end() }
                    } else data
                    val parser = SAXParserFactory.newInstance().apply { isNamespaceAware = true }.newSAXParser()
                    NavigationXML(count).also { parser.parse(xml.inputStream(), it) }
                }.getOrNull()
            }
            var name = "comicinfo.xml"
            if (!comic) {
                val keys = entries.keys.sorted()
                val opf = keys.firstOrNull { it.endsWith(".opf") }
                val nav = opf?.let { parse(entries.getValue(it))?.nav }
                name = nav?.takeIf { it in entries } ?:
                    listOf("nav.xhtml", "toc.xhtml", "nav.html", "toc.html").firstOrNull { it in entries } ?:
                    keys.firstOrNull { it.endsWith(".ncx") } ?: "nav.xhtml"
            }
            entries[name]?.let { parse(it) }?.let {
                result.starts += it.bookmarks
                result.titles = it.titles
            }
            return result
        }
    }
}

private class NavigationXML(val count: Int) : DefaultHandler() {
    val bookmarks = mutableMapOf<Int, String>()
    val titles = mutableSetOf<String>()
    private var label: StringBuilder? = null
    var nav: String? = null
    override fun resolveEntity(publicId: String?, systemId: String?) = InputSource("".reader())
    override fun startElement(uri: String, localName: String, qName: String, attrs: Attributes) {
        when (localName) {
            "item" -> if (attrs.getValue("properties")?.split(" ")?.contains("nav") == true)
                nav = attrs.getValue("href")?.substringAfterLast('/')?.lowercase()
            "Page" -> {
                val page = attrs.getValue("Image")?.toIntOrNull() ?: return
                val title = attrs.getValue("Bookmark") ?: return
                if (page in 0 until count && title.isNotEmpty()) bookmarks[page] = title
            }
            "a", "text" -> label = StringBuilder()
        }
    }
    override fun characters(ch: CharArray, start: Int, length: Int) { label?.append(ch, start, length) }
    override fun endElement(uri: String, localName: String, qName: String) {
        if (localName == "a" || localName == "text") {
            label?.toString()?.trim()?.takeIf { it.isNotEmpty() }?.let { titles.add(it.lowercase()) }
            label = null
        }
    }
}
