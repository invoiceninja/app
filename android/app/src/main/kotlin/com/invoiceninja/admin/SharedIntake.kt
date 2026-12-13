package com.invoiceninja.admin

import java.io.File
import org.json.JSONArray

/**
 * The files of the shares MainActivity has claimed, as Dart takes them
 * (docs/sharing-files-into-the-app.md). Pure but for the file system, so a JVM
 * test runs it (docs/native-tests.md).
 */
internal object SharedIntake {
  /**
   * The entries of every share in [shares] (each a JSON array of `{path, name,
   * issue?}`). A path outside [root] (`filesDir/shared_intake`) is dropped to
   * "unreadable" — only [ShareReceiverActivity]'s own copies ever belong
   * there, and nothing else may be attached and uploaded.
   */
  fun entries(shares: List<String>, root: File?): List<Map<String, String?>> {
    val out = mutableListOf<Map<String, String?>>()
    for (share in shares) {
      val entries = runCatching { JSONArray(share) }.getOrNull() ?: continue
      for (i in 0 until entries.length()) {
        val entry = entries.optJSONObject(i) ?: continue
        var path = entry.optString("path", "")
        var issue: String? = if (entry.has("issue")) entry.optString("issue") else null
        if (path.isNotEmpty() && !isInside(root, path)) {
          path = ""
          issue = "unreadable"
        }
        out.add(mapOf("path" to path, "name" to entry.optString("name", ""), "issue" to issue))
      }
    }
    return out
  }

  fun isInside(root: File?, path: String): Boolean {
    if (root == null) return false
    val file = runCatching { File(path).canonicalFile }.getOrNull() ?: return false
    return file.path.startsWith(root.path + File.separator)
  }
}
