package me.febsho.aiobooks.kit

import kotlin.test.*

class ReadingOrderTests {
    @Test fun sourcedNumbersOnly() {
        val rows = listOf(Triple("Third", "3", "Q7725634"), Triple("First", "1", "Q7725634"),
            Triple("Unnumbered", "", "Q7725634"), Triple("TV", "2", "Q21191270"),
            Triple("Issue #12", "", "Q140727568"), Triple("Issue #2", "", "Q140727568"))
        val bindings = rows.map { (title, number, type) ->
            mapOf("series" to "id", "seriesLabel" to "Series", "type" to type, "workLabel" to title, "number" to number)
                .mapValues { mapOf("value" to it.value) }
        }
        val data = kitJson.encodeToString(mapOf("results" to mapOf("bindings" to bindings))).encodeToByteArray()
        assertEquals(listOf("First", "Third"), ReadingOrder.wiki(data, false).first().works.map { it.title })
        assertEquals(listOf(2, 12), ReadingOrder.wiki(data, true).first().works.mapNotNull { it.number })
    }

    @Test fun directMangaRelations() {
        val data = """
            {"data":{"Media":{"title":{"english":"Main","native":null},"relations":{"edges":[
              {"relationType":"SEQUEL","node":{"format":"MANGA","title":{"romaji":"Next"}}},
              {"relationType":"PREQUEL","node":{"format":"TV","title":{"english":"Show"}}},
              {"relationType":"SPIN_OFF","node":{"format":"MANGA","title":{"english":"Other"}}}
            ]}}}}
        """.encodeToByteArray()
        assertEquals(listOf("Selected manga", "Sequels", "Spin-offs"), ReadingOrder.manga(data, "main").map { it.name })
        assertTrue(ReadingOrder.manga(data, "Different").isEmpty())
    }
}
