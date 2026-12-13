package com.invoiceninja.admin

import java.io.File
import java.nio.file.Files
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * A file shared into the app (docs/sharing-files-into-the-app.md): the name
 * it is saved under, whether it is converted, the one-time hand-off to
 * MainActivity, and what Dart is given.
 */
class ShareIntakeTest {
  /** The few types these cases need; the JVM has no MIME table. */
  private val types: ShareNames.MimeTypes =
      object : ShareNames.MimeTypes {
        val byExt: Map<String, String> =
            mapOf(
                "pdf" to "application/pdf", "jpg" to "image/jpeg", "jpeg" to "image/jpeg",
                "png" to "image/png", "heic" to "image/heic", "txt" to "text/plain",
                "csv" to "text/csv")

        override fun mimeFor(extension: String): String? = byExt[extension]

        override fun extensionFor(mime: String): String? =
            byExt.entries.firstOrNull { it.value == mime }?.key
      }

  private fun name(raw: String?, mime: String?, index: Int = 0): String =
      ShareNames.safeName(raw, mime, index, types)

  @Test
  fun aDotIsNotAnExtension() {
    assertEquals("Receipt 12.05.2024.pdf", name("Receipt 12.05.2024", "application/pdf"))
    assertEquals("Inv. 42.pdf", name("Inv. 42", "application/pdf"))
    assertEquals("scan.pdf", name("scan.pdf", "application/pdf"))
    assertEquals("image/jpg is image/jpeg", "photo.jpg", name("photo.jpg", "image/jpg"))
    assertEquals("A file named for one type and sent as another keeps both", "notes.txt.pdf", name("notes.txt", "application/pdf"))
  }

  @Test
  fun unsafeNames() {
    assertEquals("passwd", name("../../etc/passwd", null))
    assertEquals("a_b_c.pdf", name("a:b*c.pdf", null))
    assertEquals("x_y.pdf", name("x\u0000y.pdf", null))
    assertEquals("shared_1", name("...", null))
    assertEquals("shared_3.pdf", name("..", "application/pdf", index = 2))
    assertEquals("shared_1", name(null, null))
    assertEquals("shared_1", name("   ", null))
    assertEquals("never a hidden file", "hidden.pdf", name(".hidden.pdf", null))
  }

  @Test
  fun longNamesAreCutByBytesNeverMidCharacter() {
    val long = name("é".repeat(200) + ".pdf", null)
    assertTrue(long.endsWith(".pdf"))
    assertTrue(long.toByteArray().size <= ShareNames.MAX_BASE_BYTES + 4)
    assertFalse(long.contains('�'))
    val emoji = ShareNames.truncateUtf8("🥷".repeat(100), 150)
    assertEquals(37 * 2, emoji.length) // 37 ninjas of 4 bytes, never half a surrogate pair
    assertEquals("", ShareNames.truncateUtf8("🥷", 3))
    assertTrue("an extension is at most ten", name("a.${"x".repeat(40)}", null).length <= 2 + 10)
  }

  @Test
  fun whatIsConverted() {
    assertTrue(ShareNames.needsConversion("image/heic", "IMG_1.HEIC"))
    assertTrue("no type: the name decides", ShareNames.needsConversion(null, "IMG_1.HEIC"))
    assertTrue(ShareNames.needsConversion("application/octet-stream", "IMG_1.heic"))
    assertTrue("a wildcard: the name decides", ShareNames.needsConversion("image/*", "x.tiff"))
    assertFalse("a PNG keeps its transparency", ShareNames.needsConversion("image/*", "x.png"))
    assertFalse("a specific type is trusted", ShareNames.needsConversion("image/jpeg", "x.heic"))
    assertFalse(ShareNames.needsConversion("application/pdf", "x.pdf"))
    assertFalse(ShareNames.needsConversion(null, "noextension"))
    assertNull(ShareNames.specificMime("*/*"))
    assertNull(ShareNames.specificMime(""))
  }

  @Test
  fun aRepeatedNameIsNumbered() {
    val folder = Files.createTempDirectory("share").toFile()
    try {
      File(folder, "a.pdf").writeText("1")
      File(folder, "a (2).pdf").writeText("2")
      assertEquals("a (3).pdf", ShareNames.uniqueFile(folder, "a.pdf").name)
      File(folder, "noext").writeText("1")
      assertEquals("noext (2)", ShareNames.uniqueFile(folder, "noext").name)
    } finally {
      folder.deleteRecursively()
    }
  }

  @Test
  fun dartIsGivenOnlyFilesInsideTheIntakeFolder() {
    val base = Files.createTempDirectory("intake").toFile()
    try {
      val root = File(base, "shared_intake").apply { mkdirs() }.canonicalFile
      val inside = File(root, "a.pdf").apply { writeText("x") }
      val sibling = File(base, "shared_intake2").apply { mkdirs() }
      val share =
          JSONArray()
              .put(JSONObject().put("path", inside.path).put("name", "a.pdf"))
              .put(JSONObject().put("path", File(root, "../secret").path).put("name", "secret"))
              .put(JSONObject().put("path", File(sibling, "b.pdf").path).put("name", "b.pdf"))
              .put(JSONObject().put("path", root.path).put("name", "the folder itself"))
              .put(JSONObject().put("name", "big.mov").put("issue", "tooLarge"))
              .put("not an object")
      val out = SharedIntake.entries(listOf(share.toString(), "not json", "{}"), root)
      assertEquals(5, out.size)
      assertEquals(inside.path, out[0]["path"])
      assertNull(out[0]["issue"])
      for (i in 1..3) {
        assertEquals("", out[i]["path"])
        assertEquals("unreadable", out[i]["issue"])
      }
      assertEquals("tooLarge", out[4]["issue"])
      assertTrue(SharedIntake.entries(listOf(share.toString()), null).take(4).all { it["path"] == "" })
    } finally {
      base.deleteRecursively()
    }
  }

  @Test
  fun aHandoffTokenWorksOnceAndOnlyForWhatItNamed() {
    Handoff.drainShares()
    Handoff.drainLinks()
    val share = Handoff.stageShare("[]")
    val link = Handoff.stageLink("invoiceninja://app/clients")
    assertNull(Handoff.claim("forged"))
    assertNull(Handoff.claim(null))
    assertEquals(Handoff.Kind.LINK, Handoff.claim(link))
    assertEquals(Handoff.Kind.SHARE, Handoff.claim(share))
    assertNull("a replay finds nothing", Handoff.claim(share))
    assertEquals(listOf("[]"), Handoff.drainShares())
    assertEquals(listOf("invoiceninja://app/clients"), Handoff.drainLinks())
    assertTrue(Handoff.drainShares().isEmpty())
    // Claimed in order.
    val tokens = (1..5).map { Handoff.stageLink("l$it") }
    tokens.forEach { Handoff.claim(it) }
    assertEquals((1..5).map { "l$it" }, Handoff.drainLinks())
  }
}
