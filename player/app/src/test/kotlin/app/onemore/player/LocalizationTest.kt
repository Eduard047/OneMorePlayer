package app.onemore.player

import org.junit.Assert.assertEquals
import org.junit.Test
import org.w3c.dom.Element
import java.io.File
import javax.xml.parsers.DocumentBuilderFactory

/** The three sets of texts say the same things: same keys, same arguments, whole plurals. */
class LocalizationTest {
    private val languages = mapOf("en" to "values", "ru" to "values-ru", "uk" to "values-uk")

    /** Every translatable entry by name; a plural or an array is its parts by quantity or index. */
    private fun read(folder: String): Map<String, Map<String, String>> {
        val file = File("src/main/res/$folder/strings.xml")
        val root = DocumentBuilderFactory.newInstance().newDocumentBuilder().parse(file).documentElement
        return root.children().filter { it.getAttribute("translatable") != "false" }.associate { entry ->
            val parts = if (entry.tagName == "string") {
                mapOf("" to entry.textContent)
            } else {
                entry.children().mapIndexed { i, item ->
                    item.getAttribute("quantity").ifEmpty { "$i" } to item.textContent
                }.toMap()
            }
            "${entry.tagName} ${entry.getAttribute("name")}" to parts
        }
    }

    private fun Element.children() = (0 until childNodes.length).mapNotNull { childNodes.item(it) as? Element }

    private fun arguments(text: String) =
        Regex("""%(\d+\$)?[-+ 0,#(]*\d*(\.\d+)?[a-zA-Z%]""").findAll(text).map { it.value }.sorted().toList()

    @Test fun `every language has the same keys`() {
        val english = read("values").keys
        for (folder in languages.values) assertEquals(folder, english, read(folder).keys)
    }

    @Test fun `every language takes the same format arguments`() {
        val english = read("values")
        for (folder in languages.values) {
            for ((name, parts) in read(folder)) {
                val expected = english.getValue(name).values.first().let(::arguments)
                for ((part, text) in parts) assertEquals("$folder $name $part", expected, arguments(text))
            }
        }
    }

    @Test fun `plurals are complete`() {
        val needed = mapOf(
            "en" to setOf("one", "other"),
            "ru" to setOf("one", "few", "many", "other"),
            "uk" to setOf("one", "few", "many", "other"),
        )
        for ((language, folder) in languages) {
            for ((name, parts) in read(folder).filterKeys { it.startsWith("plurals ") }) {
                assertEquals("$folder $name", needed.getValue(language), parts.keys)
            }
        }
    }

    @Test fun `each set names its own language`() {
        for ((language, folder) in languages) {
            assertEquals(language, read(folder).getValue("string ui_language").getValue(""))
        }
    }

    @Test fun `the fallback texts have no Cyrillic letters`() {
        val found = File("src/main/res/values").listFiles()!!.flatMap { file ->
            file.readText().replace(Regex("(?s)<!--.*?-->"), "").lines()
                .filter { line -> line.any { it in '\u0400'..'\u04ff' } }
        }
        assertEquals(emptyList<String>(), found)
    }
}
