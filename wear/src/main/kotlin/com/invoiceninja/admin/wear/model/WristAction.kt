package com.invoiceninja.admin.wear.model

import com.invoiceninja.admin.wear.contract.CommandResult
import org.json.JSONArray
import org.json.JSONObject

/**
 * One tap on the wrist, kept until the phone's projection has caught up
 * with it: the command sent, how far it got, the phone's results, and what
 * it does to the screen meanwhile ([Effect]), so a start shows running and a
 * stop shows stopped at once, phone or no phone (docs/watch-apps.md § What
 * each watch must do).
 */
data class WristAction(
    val id: String,
    val kind: String,
    val at: Long,
    val userId: String,
    /** The command's JSON, sent as is. */
    val payload: String,
    /** The ids its results come back under: its own, or a batch's members'. */
    val memberIds: List<String>,
    val effects: List<Effect>,
    val delivery: Delivery = Delivery.UNSENT,
    /** The relay's reason, with [Delivery.REFUSED]. */
    val refusal: String? = null,
    val results: Map<String, CommandResult> = emptyMap(),
    /** A projection written after the phone applied it has arrived: it speaks for itself. */
    val caughtUp: Boolean = false,
    /** Its "Not recorded" has been posted. */
    val notified: Boolean = false,
    val sentAt: Long? = null,
) {
  /** Whether [effect] still shows: the phone hasn't refused it, and no projection reflects it yet. */
  fun shows(effect: Effect): Boolean {
    if (delivery == Delivery.REFUSED || caughtUp) return false
    return resultFor(effect.commandId)?.refused != true
  }

  /**
   * The phone's result for [commandId], or the whole command's: a command
   * the app couldn't read is refused `unreadable` under its own id, a
   * batch's id for a batch.
   */
  fun resultFor(commandId: String): CommandResult? = results[commandId] ?: results[id]

  /** The ids a result for this tap may come back under. */
  val resultIds: List<String>
    get() = if (id in memberIds) memberIds else memberIds + id

  /** Every member answered (or the whole command was). */
  val allAnswered: Boolean
    get() = results.containsKey(id) || memberIds.all { results.containsKey(it) }

  fun toJson(): JSONObject =
      JSONObject()
          .put("id", id)
          .put("kind", kind)
          .put("at", at)
          .put("userId", userId)
          .put("payload", payload)
          .put("memberIds", JSONArray(memberIds))
          .put("effects", JSONArray().apply { effects.forEach { put(it.toJson()) } })
          .put("delivery", delivery.name)
          .put("refusal", refusal ?: JSONObject.NULL)
          .put("results", JSONArray().apply { results.values.forEach { put(resultJson(it)) } })
          .put("caughtUp", caughtUp)
          .put("notified", notified)
          .put("sentAt", sentAt ?: JSONObject.NULL)

  companion object {
    fun fromJson(o: JSONObject): WristAction? =
        try {
          WristAction(
              id = o.getString("id"),
              kind = o.getString("kind"),
              at = o.getLong("at"),
              userId = o.getString("userId"),
              payload = o.getString("payload"),
              memberIds = o.getJSONArray("memberIds").let { a -> (0 until a.length()).map { a.getString(it) } },
              effects =
                  o.getJSONArray("effects").let { a ->
                    (0 until a.length()).mapNotNull { Effect.fromJson(a.getJSONObject(it)) }
                  },
              delivery = runCatching { Delivery.valueOf(o.getString("delivery")) }.getOrDefault(Delivery.UNSENT),
              refusal = o.optString("refusal").takeIf { it.isNotEmpty() && !o.isNull("refusal") },
              results =
                  (o.optJSONArray("results") ?: JSONArray()).let { a ->
                    (0 until a.length()).mapNotNull { resultFromJson(a.optJSONObject(it)) }.associateBy { it.id }
                  },
              caughtUp = o.optBoolean("caughtUp", false),
              notified = o.optBoolean("notified", false),
              sentAt = if (o.isNull("sentAt")) null else o.optLong("sentAt"),
          )
        } catch (e: Exception) {
          null
        }

    private fun resultJson(r: CommandResult): JSONObject =
        JSONObject()
            .put("id", r.id)
            .put("kind", r.kind)
            .put("outcome", r.outcome)
            .putOpt("reason", r.reason)
            .putOpt("at", r.at)
            .put("companyId", r.companyId)
            .put("taskId", r.taskId)
            .putOpt("from", r.from)
            .putOpt("to", r.to)
            .putOpt("runningSince", r.runningSince)
            .putOpt("saved", r.saved)
            .putOpt("handledAt", r.handledAt)

    private fun resultFromJson(o: JSONObject?): CommandResult? {
      if (o == null) return null
      return try {
        CommandResult(
            id = o.getString("id"),
            kind = o.optString("kind"),
            outcome = o.getString("outcome"),
            reason = o.optString("reason").takeIf { it.isNotEmpty() },
            at = o.optLong("at").takeIf { o.has("at") },
            companyId = o.optString("companyId"),
            taskId = o.optString("taskId"),
            from = o.optLong("from").takeIf { o.has("from") },
            to = o.optLong("to").takeIf { o.has("to") },
            runningSince = o.optLong("runningSince").takeIf { o.has("runningSince") },
            saved = if (o.has("saved")) o.optBoolean("saved") else null,
            handledAt = o.optLong("handledAt").takeIf { o.has("handledAt") },
        )
      } catch (e: Exception) {
        null
      }
    }
  }
}

/** How far a command got. */
enum class Delivery {
  /** On the watch only: no phone, or signed out. */
  UNSENT,

  /** Handed to the Data Layer; no verdict yet. */
  SENT,

  /** The phone has it (the relay replied `queued`, or `duplicate`). */
  QUEUED,

  /** The relay refused it; nothing was written. */
  REFUSED,
}

/** The task a timer runs on, and the start of its session. */
data class TaskRef(val companyId: String, val taskId: String)

/**
 * What a tap does to the screen until the phone answers. [commandId] is the
 * command (or batch member) whose result settles it.
 */
sealed class Effect {
  abstract val commandId: String
  abstract val task: TaskRef

  /** A timer started on the wrist: running from [runningSince] (the tap, or the booking's start). */
  data class Start(
      override val commandId: String,
      override val task: TaskRef,
      val runningSince: Long,
      val info: TimerInfo,
      val booking: com.invoiceninja.admin.wear.contract.Booking? = null,
      val answer: String? = null,
  ) : Effect()

  /** A timer stopped on the wrist at [stopAt] (≤ the tap). */
  data class Stop(
      override val commandId: String,
      override val task: TaskRef,
      val runningSince: Long,
      val stopAt: Long,
      val info: TimerInfo,
  ) : Effect()

  /** A start taken back in its first seconds: nothing logged. */
  data class Cancel(override val commandId: String, override val task: TaskRef, val runningSince: Long) : Effect()

  /** Undo Stop: the session runs again. */
  data class Reopen(
      override val commandId: String,
      override val task: TaskRef,
      val runningSince: Long,
      val info: TimerInfo,
  ) : Effect()

  /** Keep going: Still on it? moves on. */
  data class Keep(override val commandId: String, override val task: TaskRef, val runningSince: Long) : Effect()

  fun toJson(): JSONObject {
    val o =
        JSONObject()
            .put("commandId", commandId)
            .put("companyId", task.companyId)
            .put("taskId", task.taskId)
    when (this) {
      is Start -> {
        o.put("type", "start").put("runningSince", runningSince).put("info", info.toJson())
        booking?.let { o.put("bookingStart", it.start).put("bookingEnd", it.end) }
        answer?.let { o.put("answer", it) }
      }
      is Stop ->
          o.put("type", "stop")
              .put("runningSince", runningSince)
              .put("stopAt", stopAt)
              .put("info", info.toJson())
      is Cancel -> o.put("type", "cancel").put("runningSince", runningSince)
      is Reopen -> o.put("type", "reopen").put("runningSince", runningSince).put("info", info.toJson())
      is Keep -> o.put("type", "keep").put("runningSince", runningSince)
    }
    return o
  }

  companion object {
    fun fromJson(o: JSONObject): Effect? =
        try {
          val id = o.getString("commandId")
          val task = TaskRef(o.getString("companyId"), o.getString("taskId"))
          val since = o.getLong("runningSince")
          when (o.getString("type")) {
            "start" ->
                Start(
                    id,
                    task,
                    since,
                    TimerInfo.fromJson(o.optJSONObject("info")),
                    if (o.has("bookingStart")) {
                      com.invoiceninja.admin.wear.contract.Booking(o.getLong("bookingStart"), o.getLong("bookingEnd"))
                    } else {
                      null
                    },
                    o.optString("answer").takeIf { it.isNotEmpty() },
                )
            "stop" -> Stop(id, task, since, o.getLong("stopAt"), TimerInfo.fromJson(o.optJSONObject("info")))
            "cancel" -> Cancel(id, task, since)
            "reopen" -> Reopen(id, task, since, TimerInfo.fromJson(o.optJSONObject("info")))
            "keep" -> Keep(id, task, since)
            else -> null
          }
        } catch (e: Exception) {
          null
        }
  }
}

/** The words and figures a wrist-made timer shows until the phone's own arrive. */
data class TimerInfo(
    val title: String = "",
    val client: String = "",
    val project: String = "",
    val workedSoFar: Long = 0,
    val estimate: Long? = null,
    val stillOnItAt: Long? = null,
) {
  fun toJson(): JSONObject =
      JSONObject()
          .put("title", title)
          .put("client", client)
          .put("project", project)
          .put("workedSoFar", workedSoFar)
          .putOpt("estimate", estimate)
          .putOpt("stillOnItAt", stillOnItAt)

  companion object {
    fun fromJson(o: JSONObject?): TimerInfo {
      if (o == null) return TimerInfo()
      return TimerInfo(
          title = o.optString("title"),
          client = o.optString("client"),
          project = o.optString("project"),
          workedSoFar = o.optLong("workedSoFar"),
          estimate = if (o.has("estimate")) o.optLong("estimate") else null,
          stillOnItAt = if (o.has("stillOnItAt")) o.optLong("stillOnItAt") else null,
      )
    }
  }
}
