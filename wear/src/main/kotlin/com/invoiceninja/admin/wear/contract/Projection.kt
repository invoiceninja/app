package com.invoiceninja.admin.wear.contract

import org.json.JSONArray
import org.json.JSONObject

/**
 * The projection the phone sends on `/timer/state` (docs/watch-apps.md § A
 * watch app reads only the projection Dart builds): decoded leniently, every
 * field optional, so a message from an older or newer phone never crashes
 * the watch. Pure: no Android, for the JVM tests.
 */
const val WATCH_CONTRACT_VERSION = 1

/** A relay drops a larger projection rather than truncate it; so do we. */
const val STATE_MAX_BYTES = 48 * 1024

data class Company(val id: String, val name: String)

data class Booking(val start: Long, val end: Long)

/** A booked start worked out in advance: `booking` (from its start) or `now`. */
data class Answer(val answer: String, val startAt: Long?, val wristUntil: Long)

data class RunningTimer(
    val companyId: String,
    val taskId: String,
    val title: String,
    val client: String,
    val project: String,
    val runningSince: Long,
    /** Seconds worked on the task before this session. */
    val workedSoFar: Long,
    /** Seconds, or null for none. */
    val estimate: Long?,
    val canStop: Boolean,
    val inForm: Boolean,
    val stillOnItAt: Long?,
)

data class RecentTask(
    val companyId: String,
    val taskId: String,
    val title: String,
    val client: String,
    val project: String,
    val quickStart: Boolean,
    val wristUntil: Long?,
    val lastWorked: Long?,
    val booking: Booking?,
    val answers: List<Answer>,
)

data class TimerBlock(
    val watch: Boolean,
    val enabled: Boolean,
    val day: String?,
    val todayDone: Long,
    val stillOnItAfter: Long?,
    val timers: List<RunningTimer>,
    val recent: List<RecentTask>,
)

/** The phone's word on one of this watch's commands (a batch member's own id). */
data class CommandResult(
    val id: String,
    val kind: String,
    val outcome: String,
    val reason: String?,
    val at: Long?,
    val companyId: String,
    val taskId: String,
    val from: Long?,
    val to: Long?,
    val runningSince: Long?,
    val saved: Boolean?,
    val handledAt: Long?,
) {
  val refused: Boolean
    get() = outcome == OUTCOME_REFUSED

  companion object {
    const val OUTCOME_APPLIED = "applied"
    const val OUTCOME_REFUSED = "refused"
    const val OUTCOME_WAITING = "waiting"
    const val OUTCOME_SKIPPED = "skipped"
  }
}

data class Projection(
    val v: Int,
    val writtenAt: Long,
    val signedIn: Boolean,
    val userId: String?,
    val activeCompanyId: String?,
    val rtl: Boolean,
    val names: Boolean,
    val faceNames: Boolean,
    val companies: List<Company>,
    val strings: Map<String, String>,
    val timer: TimerBlock?,
    val results: List<CommandResult>,
) {
  fun companyName(id: String): String = companies.firstOrNull { it.id == id }?.name.orEmpty()

  /** Names and recents gone: seven days without word from the phone (DESIGN § D1). */
  fun forgetNamesAndRecents(): Projection =
      copy(
          names = false,
          faceNames = false,
          timer =
              timer?.copy(
                  recent = emptyList(),
                  timers = timer.timers.map { it.copy(title = "", client = "", project = "") },
              ),
      )
}

/** The drain's reply on `/timer/drain` (Android only). */
data class DrainReply(
    val unknown: Boolean,
    val signedIn: Boolean,
    val synced: Boolean,
    val waiting: Int,
    val unsent: Int,
    val results: List<CommandResult>,
)

/** The verdict on `/timer/reply`: `{v, id, status, reason}`. */
data class Reply(val id: String, val queued: Boolean, val reason: String?)

sealed interface Decoded {
  data class Ok(val projection: Projection) : Decoded

  /** A newer contract: "Update Invoice Ninja on your phone", and nothing sent. */
  data class TooNew(val v: Int) : Decoded

  /** Not a projection at all: kept out, the last good one stays. */
  data object Junk : Decoded
}

object ProjectionCodec {
  fun decode(text: String?): Decoded {
    if (text == null || text.isEmpty() || text.length > STATE_MAX_BYTES) return Decoded.Junk
    return try {
      val o = JSONObject(text)
      val v = o.optInt("v", -1)
      when {
        v > WATCH_CONTRACT_VERSION -> Decoded.TooNew(v)
        v != WATCH_CONTRACT_VERSION -> Decoded.Junk
        else -> Decoded.Ok(projection(o))
      }
    } catch (e: Exception) {
      Decoded.Junk
    } catch (e: StackOverflowError) {
      Decoded.Junk
    }
  }

  /**
   * [text] with every name, the recents and the pins taken out (seven days
   * without the phone), for the watch's storage; null when it isn't a projection.
   */
  fun forgetNames(text: String): String? =
      try {
        val o = JSONObject(text)
        o.put("names", false).put("faceNames", false)
        o.optJSONObject("timer")?.let { t ->
          t.put("recent", JSONArray())
          // Pinned timers are known by their names (docs/pinned-timers.md);
          // this app doesn't show them yet, but never keeps their names either.
          t.remove("pins")
          t.optJSONArray("timers")?.let { timers ->
            for (i in 0 until timers.length()) {
              timers.optJSONObject(i)?.put("title", "")?.put("client", "")?.put("project", "")
            }
          }
        }
        o.toString()
      } catch (e: Exception) {
        null
      }

  fun decodeDrain(text: String?): DrainReply? {
    if (text == null || text.isEmpty() || text.length > STATE_MAX_BYTES) return null
    return try {
      val o = JSONObject(text)
      if (o.optString("kind") != "drain") return null
      DrainReply(
          unknown = o.optBoolean("unknown", false),
          signedIn = o.optBoolean("signedIn", false),
          synced = o.optBoolean("synced", false),
          waiting = o.optInt("waiting", 0),
          unsent = o.optInt("unsent", 0),
          results = results(o.optJSONArray("results")),
      )
    } catch (e: Exception) {
      null
    }
  }

  fun decodeReply(text: String?): Reply? {
    if (text == null || text.isEmpty() || text.length > STATE_MAX_BYTES) return null
    return try {
      val o = JSONObject(text)
      val id = o.optString("id")
      if (id.isEmpty()) return null
      Reply(id, o.optString("status") == "queued", o.str("reason"))
    } catch (e: Exception) {
      null
    }
  }

  private fun projection(o: JSONObject): Projection {
    val signedIn = o.optBoolean("signedIn", false)
    val strings = mutableMapOf<String, String>()
    o.optJSONObject("strings")?.let { s ->
      for (key in s.keys()) {
        val value = s.opt(key)
        if (value is String) strings[key] = value
      }
    }
    return Projection(
        v = WATCH_CONTRACT_VERSION,
        writtenAt = o.optLong("writtenAt", 0),
        signedIn = signedIn,
        userId = o.str("userId"),
        activeCompanyId = o.str("activeCompanyId"),
        rtl = o.optBoolean("rtl", false),
        names = o.optBoolean("names", false),
        faceNames = o.optBoolean("faceNames", false),
        companies =
            objects(o.optJSONArray("companies")).mapNotNull { c ->
              val id = c.str("id") ?: return@mapNotNull null
              Company(id, c.optString("name", ""))
            },
        strings = strings,
        timer = o.optJSONObject("timer")?.let(::timerBlock),
        results = results(o.optJSONArray("results")),
    )
  }

  private fun timerBlock(t: JSONObject): TimerBlock =
      TimerBlock(
          watch = t.optBoolean("watch", false),
          enabled = t.optBoolean("enabled", false),
          day = t.str("day"),
          todayDone = t.optLong("todayDone", 0).coerceAtLeast(0),
          stillOnItAfter = t.long("stillOnItAfter")?.takeIf { it > 0 },
          timers =
              objects(t.optJSONArray("timers")).mapNotNull { r ->
                RunningTimer(
                    companyId = r.str("companyId") ?: return@mapNotNull null,
                    taskId = r.str("taskId") ?: return@mapNotNull null,
                    title = r.optString("title", ""),
                    client = r.optString("client", ""),
                    project = r.optString("project", ""),
                    runningSince = r.long("runningSince") ?: return@mapNotNull null,
                    workedSoFar = r.optLong("workedSoFar", 0).coerceAtLeast(0),
                    estimate = r.long("estimate")?.takeIf { it > 0 },
                    canStop = r.optBoolean("canStop", true),
                    inForm = r.optBoolean("inForm", false),
                    stillOnItAt = r.long("stillOnItAt"),
                )
              },
          recent =
              objects(t.optJSONArray("recent")).mapNotNull { r ->
                RecentTask(
                    companyId = r.str("companyId") ?: return@mapNotNull null,
                    taskId = r.str("taskId") ?: return@mapNotNull null,
                    title = r.optString("title", ""),
                    client = r.optString("client", ""),
                    project = r.optString("project", ""),
                    quickStart = r.optBoolean("quickStart", false),
                    wristUntil = r.long("wristUntil"),
                    lastWorked = r.long("lastWorked"),
                    booking =
                        r.optJSONObject("booking")?.let { b ->
                          val start = b.long("start")
                          val end = b.long("end")
                          if (start != null && end != null) Booking(start, end) else null
                        },
                    answers =
                        objects(r.optJSONArray("answers")).mapNotNull { a ->
                          val answer = a.str("answer")
                          val until = a.long("wristUntil")
                          if ((answer == "booking" || answer == "now") && until != null) {
                            Answer(answer, a.long("startAt"), until)
                          } else {
                            null
                          }
                        },
                )
              },
      )

  private fun results(a: JSONArray?): List<CommandResult> =
      objects(a).mapNotNull { r ->
        CommandResult(
            id = r.str("id") ?: return@mapNotNull null,
            kind = r.optString("kind", ""),
            outcome = r.str("outcome") ?: return@mapNotNull null,
            reason = r.str("reason"),
            at = r.long("at"),
            companyId = r.optString("companyId", ""),
            taskId = r.optString("taskId", ""),
            from = r.long("from"),
            to = r.long("to"),
            runningSince = r.long("runningSince"),
            saved = if (r.has("saved")) r.optBoolean("saved", false) else null,
            handledAt = r.long("handledAt"),
        )
      }

  private fun objects(a: JSONArray?): List<JSONObject> {
    if (a == null) return emptyList()
    return (0 until a.length()).mapNotNull { a.optJSONObject(it) }
  }
}

/** A non-blank string field, or null (never "null" for a JSON null). */
internal fun JSONObject.str(key: String): String? {
  val value = opt(key)
  return if (value is String && value.isNotEmpty()) value else null
}

/** A whole number field, or null for one missing, not a number or not finite. */
internal fun JSONObject.long(key: String): Long? {
  val value = opt(key)
  return when (value) {
    is Int -> value.toLong()
    is Long -> value
    is Double -> if (value.isFinite()) value.toLong() else null
    is Number -> value.toDouble().takeIf { it.isFinite() }?.toLong()
    else -> null
  }
}
