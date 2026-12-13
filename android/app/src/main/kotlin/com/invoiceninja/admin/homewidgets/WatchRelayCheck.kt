package com.invoiceninja.admin.homewidgets

import org.json.JSONArray
import org.json.JSONObject
import org.json.JSONTokener

/**
 * The envelope check every message from the Wear OS app passes before it
 * becomes a queued command (docs/watch-apps.md § The relay checks the
 * envelope; the app checks the meaning). The Kotlin twin of iOS's
 * `WatchRelayCore.swift`: both run `test/fixtures/home_widgets/watch_relay_cases.json`
 * (`WatchRelayTest`, `tools/widget_snapshot_contract.swift`).
 *
 * Pure JVM (org.json), in the app module of both builds: the F-Droid build
 * carries it and never calls it, since only the store build's Wear listener
 * (packages/store_services) delivers a message. Nothing here may throw on
 * what a watch sends.
 */
object WatchRelayCheck {
  const val VERSION = 1
  const val MAX_BYTES = 16 * 1024
  const val STATE_MAX_BYTES = 48 * 1024
  const val MAX_AGE_MS = 7L * 24 * 3600 * 1000
  const val BATCH_MAX = 6
  const val SEEN_KEPT = 500

  /** What the watch may send. Not `start`: that one needs the phone's screen. */
  val KINDS =
      setOf("stop", "stopAll", "undoStop", "keepGoing", "quickStart", "switch", "cancelStart", "batch")

  private val ID = Regex("^[A-Za-z0-9-]{1,64}$")

  /**
   * `queued` with the [command] to write (its `at` clamped to the phone's
   * clock, `source` set to `watch`), else the refusal's reason: `malformed`,
   * `tooLarge`, `version`, `unknownKind`, `wrongUser`, `expired`,
   * `duplicate`.
   */
  data class Verdict(val reason: String, val id: String? = null, val command: JSONObject? = null) {
    val queued: Boolean
      get() = reason == "queued"

    /** `{v, id, status, reason}` for the watch. A duplicate is "queued": the first copy was. */
    fun reply(): JSONObject =
        JSONObject().apply {
          put("v", VERSION)
          put("status", if (queued || reason == "duplicate") "queued" else "refused")
          if (id != null) put("id", id)
          if (!queued) put("reason", reason)
        }
  }

  fun check(bytes: ByteArray, state: JSONObject?, nowMs: Long, seen: Set<String>): Verdict =
      try {
        checkOrThrow(bytes, state, nowMs, seen)
      } catch (e: Exception) {
        // org.json throws on a non-finite number it parsed (1e400) when it
        // writes it back out: whatever it is, it is not a command.
        Verdict("malformed")
      }

  private fun checkOrThrow(bytes: ByteArray, state: JSONObject?, nowMs: Long, seen: Set<String>): Verdict {
    if (bytes.size > MAX_BYTES) return Verdict("tooLarge")
    val raw =
        try {
          if (bytes.isEmpty()) return Verdict("malformed")
          JSONTokener(String(bytes, Charsets.UTF_8)).nextValue() as? JSONObject
        } catch (e: Exception) {
          null
        } ?: return Verdict("malformed")
    val v = raw.opt("v")
    if (v !is Number || v.toDouble() != VERSION.toDouble()) return Verdict("version")
    val id = raw.opt("id") as? String
    if (id == null || !ID.matches(id)) return Verdict("malformed")
    val kind = raw.opt("kind") as? String
    if (kind == null || kind !in KINDS) return Verdict("unknownKind", id)
    val at = millis(raw.opt("at")) ?: return Verdict("malformed", id)
    val command = JSONObject(raw.toString())
    command.put("source", "watch")
    command.put("at", minOf(at, nowMs))
    if (kind == "batch") {
      val list = raw.opt("commands") as? JSONArray
      if (list == null || list.length() == 0 || list.length() > BATCH_MAX) return Verdict("malformed", id)
      val members = JSONArray()
      for (i in 0 until list.length()) {
        val m = list.opt(i) as? JSONObject ?: return Verdict("malformed", id)
        val mid = m.opt("id") as? String
        if (mid == null || !ID.matches(mid)) return Verdict("malformed", id)
        val mk = m.opt("kind") as? String
        if (mk == null || mk == "batch" || mk !in KINDS) return Verdict("unknownKind", id)
        val mat = millis(m.opt("at")) ?: return Verdict("malformed", id)
        val member = JSONObject(m.toString())
        member.put("at", minOf(mat, nowMs))
        members.put(member)
      }
      command.put("commands", members)
    }
    val user = state?.optString("userId").orEmpty()
    if (state?.optBoolean("signedIn") != true || user.isEmpty() || raw.opt("userId") != user) {
      return Verdict("wrongUser", id)
    }
    if (nowMs - at > MAX_AGE_MS) return Verdict("expired", id)
    if (id in seen) return Verdict("duplicate", id)
    return Verdict("queued", id, command)
  }

  /** Epoch ms, or null for anything but a finite, positive number in range. */
  fun millis(value: Any?): Long? {
    if (value !is Number || value is Boolean) return null
    val d = value.toDouble()
    if (d.isNaN() || d.isInfinite() || d <= 0 || d > 8.64e15) return null
    return d.toLong()
  }

  /** [seen] with [id] added, the newest [SEEN_KEPT] kept, in order. */
  fun remember(id: String, seen: List<String>): List<String> {
    val out = seen.filter { it != id }.toMutableList()
    out.add(id)
    while (out.size > SEEN_KEPT) out.removeAt(0)
    return out
  }
}
