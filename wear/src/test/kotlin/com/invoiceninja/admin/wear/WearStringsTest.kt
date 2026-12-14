package com.invoiceninja.admin.wear

import java.io.File
import javax.xml.parsers.DocumentBuilderFactory
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.w3c.dom.Element

/**
 * The watch's own words in every language (docs/watch-apps.md, Words):
 * values-<qualifier>/strings.xml for each language the phone app ships,
 * read from the source tree. A string added to values/strings.xml fails here
 * until every language has it, with the same placeholders.
 */
class WearStringsTest {
  private val res = File("src/main/res")
  private val phoneRes = File("../android/app/src/main/res")

  /** A file's strings and plurals, by name (a plural's items as one map). */
  private class Strings(val strings: Map<String, String>, val plurals: Map<String, Map<String, String>>)

  private fun read(file: File, translatableOnly: Boolean = true): Strings {
    val doc = DocumentBuilderFactory.newInstance().newDocumentBuilder().parse(file)
    val strings = linkedMapOf<String, String>()
    val plurals = linkedMapOf<String, Map<String, String>>()
    val nodes = doc.documentElement.childNodes
    for (i in 0 until nodes.length) {
      val e = nodes.item(i) as? Element ?: continue
      if (translatableOnly && e.getAttribute("translatable") == "false") continue
      when (e.tagName) {
        "string" -> strings[e.getAttribute("name")] = e.textContent
        "plurals" -> {
          val items = e.getElementsByTagName("item")
          plurals[e.getAttribute("name")] =
              (0 until items.length).associate { j ->
                val item = items.item(j) as Element
                item.getAttribute("quantity") to item.textContent
              }
        }
      }
    }
    return Strings(strings, plurals)
  }

  private fun placeholders(s: String) = Regex("%\\d+\\$[sd]").findAll(s).map { it.value }.sorted().toList()

  /** Each `values-<qualifier>` holding [name]. */
  private fun qualifiers(dir: File, name: String) =
      dir.listFiles().orEmpty()
          .filter { it.name.startsWith("values-") && File(it, name).isFile }
          .map { it.name.removePrefix("values-") }
          .toSet()

  private val locales get() = qualifiers(res, "strings.xml")

  @Test
  fun `every language of the phone app has the watch's words`() {
    val phone = qualifiers(phoneRes, "widget_strings.xml")
    assertTrue("no phone translations at ${phoneRes.absolutePath}", phone.isNotEmpty())
    assertEquals(phone, locales)
  }

  @Test
  fun `every translation has every string with its placeholders`() {
    val base = read(File(res, "values/strings.xml"))
    for (locale in locales.sorted()) {
      val file = File(res, "values-$locale/strings.xml")
      val t = read(file, translatableOnly = false)
      assertEquals("$locale: strings", base.strings.keys, t.strings.keys)
      assertEquals("$locale: plurals", base.plurals.keys, t.plurals.keys)
      for ((name, en) in base.strings) {
        val s = t.strings[name] ?: continue
        assertFalse("$locale.$name is blank", s.isBlank())
        assertEquals("$locale.$name: placeholders", placeholders(en), placeholders(s))
        if ("—" !in en) assertFalse("$locale.$name: an em dash", "—" in s)
      }
      for ((name, en) in base.plurals) {
        val items = t.plurals[name] ?: continue
        assertTrue("$locale.$name has no 'other'", "other" in items)
        for ((quantity, s) in items) {
          assertEquals("$locale.$name[$quantity]: placeholders", placeholders(en.getValue("other")), placeholders(s))
        }
      }
      // Android reads an apostrophe only escaped (\').
      val raw = file.readText()
      assertFalse("$locale: an unescaped apostrophe", Regex("(?<!\\\\)'").containsMatchIn(raw.substringAfter("<resources>")))
    }
  }
}
