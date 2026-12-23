package me.febsho.aiobooks.kit

import kotlin.test.*

class BookChapterTests {
    @Test fun matchingAudioEditions() {
        val json = """{"products":[
      {"asin":"B000000001","title":"Élan!","authors":[{"name":"J. Doe"}],"runtime_length_min":98},
      {"asin":"B000000002","language":"english","title":"Elan","authors":[{"name":"J Doe"}],"runtime_length_min":100},
      {"asin":"B000000003","title":"Elan II","authors":[{"name":"J Doe"}],"runtime_length_min":100},
      {"asin":"B000000004","title":"Elan","authors":[{"name":"Jane Doe"}],"runtime_length_min":100},
      {"asin":"B000000005","title":"Elan","authors":[{"name":"J Doe"}],"runtime_length_min":104},
      {"asin":"../badpath","title":"Elan","authors":[{"name":"J Doe"}],"runtime_length_min":100}
    ]}""".encodeToByteArray()
        assertEquals(listOf("B000000002", "B000000001"), BookChapters.candidates(json, "ELAN", "j doe", 6000.0))
        assertEquals(listOf("B000000001"), BookChapters.candidates(json, "Elan", "J Doe", 6000.0, "de-DE"))
        assertFalse(BookChapters.searchable("Elan", " "))
    }

    @Test fun onlineAudioOffsets() {
        val json = """{"runtimeLengthMs":20000000,"brandIntroDurationMs":5000,"chapters":[{"title":"A","startOffsetMs":0,"lengthMs":9995000},{"title":"B","startOffsetMs":9995000,"lengthMs":10000000}]}"""
        val result = assertNotNull(BookChapters.parse(json.encodeToByteArray(), 20200.0))
        assertEquals(listOf(5.05, 10100.0), result.cuts.map { it.start })
        assertNull(BookChapters.parse(json.encodeToByteArray(), 19600.0))
        for (invalid in listOf("0", "-1", "123", "20000000")) {
            val changed = json.replace("9995000,\"length", invalid + ",\"length")
            assertNull(BookChapters.parse(changed.encodeToByteArray(), 20000.0))
        }
        assertNull(BookChapters.parse(ByteArray(BookChapters.byteLimit + 1), 20000.0))
    }

    @Test fun chaptersAcrossFiles() {
        val tracks = listOf(AudioTrack(100.0), AudioTrack(60.0))
        val state = PlayerState(2, tracks)
        assertNull(BookChapters.embedded(tracks))
        val markers = tracks.map { it.copy(chapters = listOf(AudioChapter(title = "Track"))) }
        assertNull(BookChapters.embedded(markers.map(BookChapters::mediaTrack)))
        assertEquals(2, BookChapters.embedded(markers)?.size)
        assertEquals(100.0, state.section(1)?.start)
        state.setChapters(listOf(AudioChapter(), AudioChapter(70.0), AudioChapter(130.0)))
        assertEquals(60.0, state.section(1)?.duration)
        assertEquals(PlaybackLocation(1, 10.0), state.scrub(1, 40.0))
        assertEquals(PlaybackLocation(1, 30.0), state.section(2)?.location)
        assertEquals(1, state.timeline?.chapterIndex(PlaybackLocation(1, 0.0)))
        val embedded = BookChapters.embedded(listOf(tracks[0], AudioTrack(60.0, listOf(AudioChapter(), AudioChapter(20.0)))))
        assertEquals(listOf(0.0, 100.0, 120.0), embedded?.map { it.start })
        assertNull(BookChapters.embedded(listOf(AudioTrack(60.0, listOf(AudioChapter(20.0), AudioChapter())))))
    }

    @Test fun audibleStoresAndContributors() {
        val json = """{"products":[{"asin":"B00NWCPRBU","title":"Der Marsianer","subtitle":"Roman","language":"german",
    "authors":[{"name":"Andy Weir"},{"name":"Jürgen Langowski — Translator"}],
    "narrators":[{"name":"Richard Barenberg"}],"runtime_length_min":756}]}""".encodeToByteArray()
        val editions = BookChapters.editions(json, BookChapters.Store.de)
        val edition = editions.first()
        assertEquals("de", edition.store.region)
        assertEquals("us", BookChapters.Store.com.region)
        assertEquals(listOf("Andy Weir"), edition.authors)
        assertEquals("Richard Barenberg", edition.narrator)
        assertEquals("Roman", edition.subtitle)
        for (suffix in listOf(" (Unabridged)", " ungekürzt", " [MP3]", " (Space, Band 1)", " - Roman", ": Roman", ", Band 1")) {
            val matches = BookChapters.matches(editions, "Der Marsianer" + suffix, "Weir, Andy & Guest", 45393.0, "de")
            assertEquals("B00NWCPRBU", matches.first().asin)
        }
        for (author in listOf("Jürgen Langowski", "Weir", "Andy Weirson"))
            assertTrue(BookChapters.matches(editions, edition.title, author, edition.duration).isEmpty())
        val wrong = """{"asin":"B00NWCPRBU","region":"us","runtimeLengthMs":600000,"chapters":[{"title":"A","startOffsetMs":0,"lengthMs":300000},{"title":"B","startOffsetMs":300000,"lengthMs":300000}]}""".encodeToByteArray()
        assertNull(BookChapters.parse(wrong, 600.0, edition, true))
    }

    @Test fun manualOffsetsAndTolerance() {
        val data = """{"runtimeLengthMs":1200000,"chapters":[
      {"title":"A","startOffsetMs":0,"lengthMs":400000},
      {"title":"B","startOffsetMs":400000,"lengthMs":400000},
      {"title":"C","startOffsetMs":800000,"lengthMs":400000}]}""".encodeToByteArray()
        fun starts(duration: Double, manual: Boolean = false) =
            BookChapters.parse(data, duration, manual = manual)?.cuts?.map { it.start }
        assertEquals(400.0, BookChapters.tolerance(20000.0))
        assertEquals(listOf(0.0, 340.0, 680.0), starts(1020.0))
        assertNull(starts(1019.0))
        assertEquals(listOf(0.0, 400.0), starts(800.0, true))
        assertEquals(listOf(0.0, 400.0, 800.0), starts(1500.0, true))
        assertNull(starts(400.0, true))
    }
}
