package com.invoiceninja.admin

import android.webkit.MimeTypeMap
import java.io.File

/**
 * What `ShareReceiverActivity` makes of a shared file's name and type: the
 * name it is saved under, and whether it is converted to JPEG
 * (docs/sharing-files-into-the-app.md). Pure, apart from the MIME table, which
 * a test passes in (docs/native-tests.md).
 */
internal object ShareNames {
  /** Android's MIME table, or a test's. */
  interface MimeTypes {
    fun mimeFor(extension: String): String?

    fun extensionFor(mime: String): String?
  }

  object AndroidMimeTypes : MimeTypes {
    override fun mimeFor(extension: String): String? =
        MimeTypeMap.getSingleton().getMimeTypeFromExtension(extension)

    override fun extensionFor(mime: String): String? =
        MimeTypeMap.getSingleton().getExtensionFromMimeType(mime)
  }

  /** A file name's base, in UTF-8 bytes — well inside the 255-byte limit. */
  const val MAX_BASE_BYTES = 150

  /** Image types the server takes as-is; any other image is converted. */
  val SERVER_IMAGE_TYPES =
      setOf("image/jpeg", "image/jpg", "image/png", "image/gif", "image/webp")
  val SERVER_IMAGE_EXTENSIONS = setOf("jpg", "jpeg", "png", "gif", "webp")
  val IMAGE_EXTENSIONS =
      SERVER_IMAGE_EXTENSIONS + setOf("heic", "heif", "bmp", "tif", "tiff", "svg")

  /**
   * An image the server won't take. A specific `image/…` type is trusted; when
   * the sender gave none, or a generic one (`application/octet-stream` from some
   * file managers), the extension decides — a HEIC must not slip through as
   * "not an image" and die as a 422 on upload.
   */
  fun needsConversion(mime: String?, name: String): Boolean {
    val ext = name.substringAfterLast('.', "").lowercase()
    // A wildcard `image/*` says nothing about which image: decide by the name,
    // or a JPEG gets re-encoded and a PNG loses its transparency.
    val type = specificMime(mime)
    val typeIsImage = type?.startsWith("image/") == true
    if (!typeIsImage && ext !in IMAGE_EXTENSIONS) return false
    return if (typeIsImage) type !in SERVER_IMAGE_TYPES else ext !in SERVER_IMAGE_EXTENSIONS
  }

  /** [mime] when it names a type — not empty, a wildcard, or octet-stream. */
  fun specificMime(mime: String?): String? =
      mime?.takeIf {
        it.isNotEmpty() && it != "application/octet-stream" && !it.endsWith("/*")
      }

  /**
   * The sending app's name for the file, made safe as a file name, with an
   * extension that names what the file IS — the server and Dart's validation
   * both read the type from it.
   *
   * A dot is not an extension: "Receipt 12.05.2024" or "Inv. 42" for a PDF
   * keeps its whole name and gains `.pdf`. A trailing word is kept as the
   * extension only when it names the type the provider reports (or the
   * provider reports none). The base is truncated by UTF-8 bytes, never the
   * extension, and never mid-character.
   */
  fun safeName(
      raw: String?,
      mime: String?,
      index: Int,
      types: MimeTypes = AndroidMimeTypes,
  ): String {
    val cleaned =
        (raw ?: "")
            .substringAfterLast('/')
            .replace(Regex("[\\\\/:*?\"<>|\\p{Cntrl}]"), "_")
            .trim()
            .trimStart('.')
    val specificMime = specificMime(mime)
    val dot = cleaned.lastIndexOf('.')
    val tail = if (dot > 0) cleaned.substring(dot + 1).lowercase() else ""
    val tailMime = tail.takeIf { it.isNotEmpty() }?.let { types.mimeFor(it) }
    val mimeExt = specificMime?.let { extensionFor(it, types) }
    val (base, ext) =
        when {
          tailMime != null && (specificMime == null || sameType(tailMime, specificMime)) ->
              cleaned.substring(0, dot) to tail
          mimeExt != null -> cleaned to mimeExt
          tail.isNotEmpty() -> cleaned.substring(0, dot) to tail
          else -> cleaned to ""
        }
    // Nothing but dots would name the folder itself ("." / "..").
    val safeBase =
        truncateUtf8(base.trim(), MAX_BASE_BYTES).takeIf { b ->
          b.any { it != '.' && !it.isWhitespace() }
        } ?: "shared_${index + 1}"
    return if (ext.isEmpty()) safeBase else "$safeBase.${ext.take(10)}"
  }

  private fun extensionFor(mime: String, types: MimeTypes): String? =
      if (mime == "image/jpg") "jpg" else types.extensionFor(mime)

  fun sameType(a: String, b: String): Boolean {
    fun norm(t: String) = if (t.equals("image/jpg", ignoreCase = true)) "image/jpeg" else t.lowercase()
    return norm(a) == norm(b)
  }

  /** The longest prefix of [s] that fits [maxBytes] of UTF-8, whole code points only. */
  fun truncateUtf8(s: String, maxBytes: Int): String {
    var bytes = 0
    var end = 0
    while (end < s.length) {
      val codePoint = s.codePointAt(end)
      val length =
          when {
            codePoint < 0x80 -> 1
            codePoint < 0x800 -> 2
            codePoint < 0x10000 -> 3
            else -> 4
          }
      if (bytes + length > maxBytes) break
      bytes += length
      end += Character.charCount(codePoint)
    }
    return s.substring(0, end)
  }

  /** [name] in [folder], or `name (2).ext`… when a multi-share repeats it. */
  fun uniqueFile(folder: File, name: String): File {
    var candidate = File(folder, name)
    var n = 2
    while (candidate.exists()) {
      val base = name.substringBeforeLast('.', name)
      val ext = name.substringAfterLast('.', "")
      candidate = File(folder, if (ext.isEmpty()) "$base ($n)" else "$base ($n).$ext")
      n++
    }
    return candidate
  }
}
