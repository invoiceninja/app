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
    /** The active company's pinned timers (docs/pinned-timers.md); none
     * without [names]. */
    val pins: List<Pin> = emptyList(),
    /** The active company's recently worked tasks that aren't running,
     * newest work first: the Quick Settings tile's Resume reads the first. */
    val recent: List<Recent> = emptyList(),
    /** Filled for a watch, Siri or the Quick Settings tile with [enabled]
     * false too (docs/timer-everywhere.md). */
    val watch: Boolean = false,
    val siri: Boolean = false,
    val tile: Boolean = false,
) {
  /** A recently worked task: what a start from outside the app may resume. */
  data class Recent(
      val companyId: String,
      val taskId: String,
      val title: String,
      val client: String,
      val project: String,
      val quickStart: Boolean,
      val validUntil: Long?,
      /** The watch's rule, past midnight: written for Siri and the tile. */
      val siriUntil: Long?,
      /** Worked so far (s), for the session a start shows before the app runs. */
      val worked: Long?,
      val estimate: Long?,
  ) {
    /**
     * Until when a start from outside the app may begin it in place: its
     * `siriUntil`, else its `validUntil` when it is a quick start; null when
     * it never could (`TimerIntentsCore.quickUntil`, the iPhone's rule).
     */
    val quickUntil: Long?
      get() = siriUntil ?: if (quickStart) validUntil else null
  }

  /** A pinned timer: a start names it by [pin], and the app reads its
   * description and Billable from its own store. */
  data class Pin(
      val companyId: String,
      val taskId: String,
      val pin: String,
      val title: String,
      val quickStart: Boolean,
      val validUntil: Long?,
      /** When its running session began, for a pin whose task runs: its
       * launcher shortcut then reads Stop and stops that session. */
      val runningSince: Long? = null,
      /** Its task status's own colour, `#RRGGBB`, or empty for none. */
      val color: String = "",
      /** What tells it apart from another pin of the same title, or empty. */
      val detail: String = "",
      /** Running and open in its edit form: no Stop from outside the app. */
      val inForm: Boolean = false,
  ) {
    val running: Boolean
      get() = runningSince != null
  }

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

  /**
   * Whether the block carries its content (`TimerSurface.filled`): with
   * `enabled` false and nothing else asking, it carries the pins alone.
   */
  val filled: Boolean
    get() = enabled || watch || siri || tile

  companion object {
    /** A pin's `color`: `#RRGGBB` only, anything else is no colour. */
    private val HEX_COLOR = Regex("^#[0-9A-Fa-f]{6}$")

    /** The newest `timer.v` this reader understands (`kTimerContractVersion`). */
    const val VERSION = 1

    /** The block in [json], or null when the snapshot has none. */
    fun parse(json: JSONObject?): TimerBlock? {
      if (json == null) return null
      val version = json.optVersion()
      val timers = json.optJSONArray("timers").objects().mapNotNull(::timer)
      val names = json.optBoolean("names", false)
      return TimerBlock(
          version = version,
          tooNew = version > VERSION,
          enabled = json.optBoolean("enabled", false),
          names = names,
          stillOnItAfterSeconds = json.optCountOrNull("stillOnItAfter")?.takeIf { it > 0 },
          day = json.optString("day", ""),
          todayDone = json.optCount("todayDone").coerceAtLeast(0),
          todayStart = json.optEpochMs("todayStart"),
          timers = timers,
          runningCount = json.optInt("runningCount", timers.size).coerceAtLeast(timers.size),
          pins = if (names) json.optJSONArray("pins").objects().mapNotNull(::pin) else emptyList(),
          recent = json.optJSONArray("recent").objects().mapNotNull(::recent),
          watch = json.optBoolean("watch", false),
          siri = json.optBoolean("siri", false),
          tile = json.optBoolean("tile", false),
      )
    }

    /** One `recent[]` entry; null without its ids. */
    fun recent(r: JSONObject): Recent? {
      val companyId = r.optString("companyId", "")
      val taskId = r.optString("taskId", "")
      if (companyId.isEmpty() || taskId.isEmpty()) return null
      return Recent(
          companyId = companyId,
          taskId = taskId,
          title = r.optString("title", ""),
          client = r.optString("client", ""),
          project = r.optString("project", ""),
          quickStart = r.optBoolean("quickStart", false),
          validUntil = r.optEpochMs("validUntil")?.takeIf { it > 0 },
          siriUntil = r.optEpochMs("siriUntil")?.takeIf { it > 0 },
          worked = r.optCountOrNull("worked")?.coerceAtLeast(0),
          estimate = r.optCountOrNull("estimate")?.takeIf { it > 0 },
      )
    }

    /** One `pins[]` entry; null without its ids. */
    fun pin(p: JSONObject): Pin? {
      val companyId = p.optString("companyId", "")
      val taskId = p.optString("taskId", "")
      val pin = p.optString("pin", "")
      if (companyId.isEmpty() || taskId.isEmpty() || pin.isEmpty()) return null
      return Pin(
          companyId = companyId,
          taskId = taskId,
          pin = pin,
          title = p.optString("title", ""),
          quickStart = p.optBoolean("quickStart", false),
          validUntil = p.optEpochMs("validUntil"),
          runningSince =
              if (p.optBoolean("running", false)) p.optEpochMs("runningSince")?.takeIf { it > 0 } else null,
          color = p.optString("color", "").takeIf { HEX_COLOR.matches(it) }.orEmpty(),
          detail = p.optString("detail", ""),
          inForm = p.optBoolean("inForm", false),
      )
    }

    /** One `timers[]` entry; null without the ids and the start it needs. */
    fun timer(t: JSONObject): Timer? {
      val since = t.optEpochMs("runningSince") ?: return null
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
          workedSoFar = t.optCount("workedSoFar").coerceAtLeast(0),
          estimate = t.optCountOrNull("estimate")?.takeIf { it > 0 },
          canStop = t.optBoolean("canStop", false),
          inForm = t.optBoolean("inForm", false),
          stillOnItAt = t.optEpochMs("stillOnItAt"),
      )
    }

    private fun JSONArray?.objects(): List<JSONObject> =
        if (this == null) emptyList() else (0 until length()).mapNotNull { optJSONObject(it) }
  }
}
