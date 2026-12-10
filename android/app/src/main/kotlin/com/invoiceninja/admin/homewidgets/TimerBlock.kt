package com.invoiceninja.admin.homewidgets

import org.json.JSONArray
import org.json.JSONObject

/**
 * The snapshot's `timer` block — the Kotlin twin of `TimerSurface`
 * (`lib/domain/home_widgets/timer_surface.dart`), read by the timer
 * notification (docs/timer-everywhere.md).
 *
 * Lenient: every field is optional, and a block newer than [VERSION] is read
 * as [tooNew], which the notification treats as "end everything" — the same
 * as a missing block or `enabled: false`.
 */
data class TimerBlock(
    val version: Int,
    val tooNew: Boolean,
    val enabled: Boolean,
    /** False under App Lock: every title, client and project is then "". */
    val names: Boolean,
    val stillOnItAfterSeconds: Long?,
    /** `yyyy-MM-dd`, the device's day [todayDone] and [todayStart] are for. */
    val day: String,
    val todayDone: Long,
    val todayStart: Long?,
    val timers: List<Timer>,
    val runningCount: Int,
) {
  data class Timer(
      val companyId: String,
      val taskId: String,
      val title: String,
      val client: String,
      val project: String,
      val runningSince: Long,
      val workedSoFar: Long,
      val estimate: Long?,
      val canStop: Boolean,
      val inForm: Boolean,
      val stillOnItAt: Long?,
  ) {
    /** The session, as a queued command and a stop record name it. */
    val sessionKey: String
      get() = "$companyId|$taskId|$runningSince"

    fun toJson(): JSONObject =
        JSONObject()
            .put("companyId", companyId)
            .put("taskId", taskId)
            .put("title", title)
            .put("client", client)
            .put("project", project)
            .put("runningSince", runningSince)
            .put("workedSoFar", workedSoFar)
            .apply { estimate?.let { put("estimate", it) } }
            .put("canStop", canStop)
            .put("inForm", inForm)
            .apply { stillOnItAt?.let { put("stillOnItAt", it) } }
  }

  /** Whether the notification has anything to show. */
  val live: Boolean
    get() = enabled && !tooNew

  companion object {
    /** The newest `timer.v` this reader understands (`kTimerContractVersion`). */
    const val VERSION = 1

    /** The block in [json], or null when the snapshot has none. */
    fun parse(json: JSONObject?): TimerBlock? {
      if (json == null) return null
      val version = json.optInt("v", 0)
      val timers = json.optJSONArray("timers").objects().mapNotNull(::timer)
      return TimerBlock(
          version = version,
          tooNew = version > VERSION,
          enabled = json.optBoolean("enabled", false),
          names = json.optBoolean("names", false),
          stillOnItAfterSeconds = json.optLongOrNull("stillOnItAfter")?.takeIf { it > 0 },
          day = json.optString("day", ""),
          todayDone = json.optLong("todayDone", 0).coerceAtLeast(0),
          todayStart = json.optLongOrNull("todayStart"),
          timers = timers,
          runningCount = json.optInt("runningCount", timers.size).coerceAtLeast(timers.size),
      )
    }

    /** One `timers[]` entry; null without the ids and the start it needs. */
    fun timer(t: JSONObject): Timer? {
      val since = t.optLongOrNull("runningSince") ?: return null
      val companyId = t.optString("companyId", "")
      val taskId = t.optString("taskId", "")
      if (companyId.isEmpty() || taskId.isEmpty() || since <= 0) return null
      return Timer(
          companyId = companyId,
          taskId = taskId,
          title = t.optString("title", ""),
          client = t.optString("client", ""),
          project = t.optString("project", ""),
          runningSince = since,
          workedSoFar = t.optLong("workedSoFar", 0).coerceAtLeast(0),
          estimate = t.optLongOrNull("estimate")?.takeIf { it > 0 },
          canStop = t.optBoolean("canStop", false),
          inForm = t.optBoolean("inForm", false),
          stillOnItAt = t.optLongOrNull("stillOnItAt"),
      )
    }

    private fun JSONArray?.objects(): List<JSONObject> =
        if (this == null) emptyList() else (0 until length()).mapNotNull { optJSONObject(it) }

    private fun JSONObject.optLongOrNull(key: String): Long? =
        if (has(key) && !isNull(key)) optLong(key) else null
  }
}
