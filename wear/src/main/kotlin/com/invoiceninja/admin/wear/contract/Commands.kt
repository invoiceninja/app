package com.invoiceninja.admin.wear.contract

import java.util.UUID
import org.json.JSONArray
import org.json.JSONObject

/**
 * The queued commands the watch sends (docs/watch-apps.md § Every watch
 * command is a queued command, stamped at the tap): the same `WidgetCommand`
 * kinds the Lock Screen writes, `v: 1`, a UUID per tap, the projection's
 * `userId`, `at` the tap. The relay sets `source: "watch"`. Pure.
 */
data class TimerRef(val companyId: String, val taskId: String, val runningSince: Long)

/** What a start asks for: plain, or a booked one's [answer] with its [bookedStart]. */
data class StartRef(
    val companyId: String,
    val taskId: String,
    val answer: String? = null,
    val bookedStart: Long? = null,
)

/** One built command: its JSON and the ids its results come back under. */
data class Built(val id: String, val kind: String, val at: Long, val json: String, val memberIds: List<String>)

/** A batch member before it is wrapped: its own id, kind, `at` and fields. */
class Member internal constructor(val id: String, val kind: String, internal val body: JSONObject)

class CommandBuilder(private val newId: () -> String = { UUID.randomUUID().toString() }) {

  fun stop(userId: String, at: Long, timer: TimerRef, stopAt: Long? = null): Built =
      single(userId, at, stopMember(at, timer, stopAt))

  fun stopAll(userId: String, at: Long, timers: List<TimerRef>, stopAt: Long? = null): Built {
    val body =
        JSONObject().put(
            "timers",
            JSONArray().apply { timers.forEach { put(ref(it)) } },
        )
    if (stopAt != null) body.put("stopAt", minOf(stopAt, at))
    return single(userId, at, Member(newId(), KIND_STOP_ALL, body))
  }

  fun quickStart(userId: String, at: Long, start: StartRef): Built =
      single(userId, at, quickStartMember(at, start))

  fun switch(userId: String, at: Long, from: TimerRef, to: StartRef, switchAt: Long? = null): Built {
    val body = JSONObject().put("from", ref(from)).put("to", start(to))
    if (switchAt != null) body.put("switchAt", minOf(switchAt, at))
    return single(userId, at, Member(newId(), KIND_SWITCH, body))
  }

  fun cancelStart(userId: String, at: Long, timer: TimerRef, booking: Booking? = null): Built =
      single(userId, at, cancelStartMember(at, timer, booking))

  fun undoStop(userId: String, at: Long, timer: TimerRef, stoppedAt: Long): Built =
      single(userId, at, undoStopMember(at, timer, stoppedAt))

  fun keepGoing(userId: String, at: Long, timer: TimerRef): Built =
      single(userId, at, Member(newId(), KIND_KEEP_GOING, ref(timer)))

  /** Wrong task?, Change end time, Undo Stop both: one tap, in order, 1 to 6 members. */
  fun batch(userId: String, at: Long, members: List<Member>): Built {
    require(members.size in 1..MAX_BATCH) { "a batch holds 1 to $MAX_BATCH commands" }
    val id = newId()
    val list = JSONArray()
    for (m in members) {
      list.put(JSONObject(m.body.toString()).put("id", m.id).put("kind", m.kind))
    }
    val json =
        envelope(id, KIND_BATCH, userId, at).put("commands", list).toString()
    return Built(id, KIND_BATCH, at, json, members.map { it.id })
  }

  // Members, for a batch (each carries its own `at`).

  fun stopMember(at: Long, timer: TimerRef, stopAt: Long? = null): Member {
    val body = ref(timer).put("at", at)
    if (stopAt != null) body.put("stopAt", minOf(stopAt, at))
    return Member(newId(), KIND_STOP, body)
  }

  fun quickStartMember(at: Long, start: StartRef): Member =
      Member(newId(), KIND_QUICK_START, start(start).put("at", at))

  fun cancelStartMember(at: Long, timer: TimerRef, booking: Booking? = null): Member {
    val body = ref(timer).put("at", at)
    if (booking != null) body.put("bookedStart", booking.start).put("bookedEnd", booking.end)
    return Member(newId(), KIND_CANCEL_START, body)
  }

  fun undoStopMember(at: Long, timer: TimerRef, stoppedAt: Long): Member =
      Member(newId(), KIND_UNDO_STOP, ref(timer).put("stoppedAt", stoppedAt).put("at", at))

  private fun single(userId: String, at: Long, m: Member): Built {
    val o = envelope(m.id, m.kind, userId, at)
    for (key in m.body.keys()) {
      if (key != "at") o.put(key, m.body.get(key))
    }
    return Built(m.id, m.kind, at, o.toString(), listOf(m.id))
  }

  private fun envelope(id: String, kind: String, userId: String, at: Long): JSONObject =
      JSONObject()
          .put("v", WATCH_CONTRACT_VERSION)
          .put("id", id)
          .put("kind", kind)
          .put("userId", userId)
          .put("at", at)

  private fun ref(t: TimerRef): JSONObject =
      JSONObject()
          .put("companyId", t.companyId)
          .put("taskId", t.taskId)
          .put("runningSince", t.runningSince)

  private fun start(s: StartRef): JSONObject {
    val o = JSONObject().put("companyId", s.companyId).put("taskId", s.taskId)
    if (s.answer != null) {
      o.put("answer", s.answer)
      if (s.bookedStart != null) o.put("bookedStart", s.bookedStart)
    }
    return o
  }

  companion object {
    const val KIND_STOP = "stop"
    const val KIND_STOP_ALL = "stopAll"
    const val KIND_QUICK_START = "quickStart"
    const val KIND_SWITCH = "switch"
    const val KIND_CANCEL_START = "cancelStart"
    const val KIND_UNDO_STOP = "undoStop"
    const val KIND_KEEP_GOING = "keepGoing"
    const val KIND_BATCH = "batch"
    const val MAX_BATCH = 6

    /** The command's largest size the relay takes. */
    const val MAX_BYTES = 16 * 1024
  }
}
