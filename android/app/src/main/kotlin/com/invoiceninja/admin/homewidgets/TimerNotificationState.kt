package com.invoiceninja.admin.homewidgets

import org.json.JSONArray
import org.json.JSONObject

/**
 * What the timer notification remembers between renders — its own taps, which
 * the snapshot doesn't know of yet (docs/timer-everywhere.md):
 *
 * - [stops]: each Stop tapped here, with the timer as it was shown, so the
 *   stopped card can say when and how long, offer Undo for 15 minutes, and
 *   keep the session hidden until the app writes a snapshot after it (a drain
 *   on a background launch writes none);
 * - [keepGoing]: each Keep going, so "Still on it?" goes at once;
 * - [dismissed]: the running set the user swiped away (Android 14+), hidden
 *   until it changes;
 * - [starts]: each Resume tapped on the Quick Settings tile, shown running
 *   from the tap until the app writes a snapshot after it (a drain on a
 *   background launch writes none), as iOS shows Siri's (`pendingStarts`).
 *
 * Kept in `noBackupFilesDir` beside the snapshot (`WidgetStore`): it names
 * tasks, and a restored copy would belong to another device.
 */
data class TimerNotificationState(
    val stops: List<StopRecord> = emptyList(),
    val keepGoing: Map<String, Long> = emptyMap(),
    val dismissed: String? = null,
    val starts: List<StartRecord> = emptyList(),
) {
  /** Where a Stop tapped here has got to. */
  enum class Phase {
    /** Queued, and the short service is sending it. */
    SYNCING,

    /** The drain said it reached the server. */
    SYNCED,

    /** The drain couldn't send it (offline, a server error): it goes later. */
    OFFLINE,

    /** For a company that isn't the app's active one, or signed out: it goes when the app opens. */
    LATER,

    /**
     * The drain dropped it without stopping anything: the timer changed on
     * another device since the tap, or the tap was too old. Nothing is left
     * to send, and there is nothing to undo.
     */
    NOT_APPLIED,
  }

  data class StopRecord(
      /** The queued command's id. */
      val id: String,
      val timer: TimerBlock.Timer,
      /** The tap, epoch ms — every timer a Stop all stopped shares it. */
      val stoppedAt: Long,
      val phase: Phase,
      /** When Undo Stop was tapped, if it was. */
      val undoneAt: Long? = null,
  )

  /** A start queued here (the tile's Resume), shown before the app applies it. */
  data class StartRecord(
      /** The queued `quickStart`'s id. */
      val id: String,
      /**
       * The session as shown: from the tap, or from where the app started it
       * (a resumed entry runs from its own start), once a drain has said.
       */
      val timer: TimerBlock.Timer,
      /** The tap, epoch ms. */
      val startedAt: Long,
      /** The drain said it wasn't started: shown no more. */
      val refused: Boolean = false,
  )

  fun toJson(): JSONObject =
      JSONObject()
          .put(
              "stops",
              JSONArray().apply {
                for (s in stops) {
                  put(
                      JSONObject()
                          .put("id", s.id)
                          .put("timer", s.timer.toJson())
                          .put("stoppedAt", s.stoppedAt)
                          .put("phase", s.phase.name)
                          .apply { s.undoneAt?.let { put("undoneAt", it) } },
                  )
                }
              },
          )
          .put("keepGoing", JSONObject().apply { keepGoing.forEach { (k, v) -> put(k, v) } })
          .apply { dismissed?.let { put("dismissed", it) } }
          .put(
              "starts",
              JSONArray().apply {
                for (s in starts) {
                  put(
                      JSONObject()
                          .put("id", s.id)
                          .put("timer", s.timer.toJson())
                          .put("startedAt", s.startedAt)
                          .put("refused", s.refused),
                  )
                }
              },
          )

  /**
   * Drops what no render needs any more: a stop past its Undo window that the
   * app has written a snapshot after (or that was undone and written after),
   * and all but the newest [MAX_KEPT] of each list.
   */
  fun pruned(now: Long, snapshotWrittenAt: Long): TimerNotificationState {
    val kept =
        stops
            .filter { s ->
              val settled = snapshotWrittenAt > maxOf(s.stoppedAt, s.undoneAt ?: 0L)
              !(settled && now - s.stoppedAt > UNDO_WINDOW_MS) && now - s.stoppedAt < FORGET_AFTER_MS
            }
            .sortedByDescending { it.stoppedAt }
            .take(MAX_KEPT)
    val goings = keepGoing.entries.sortedByDescending { it.value }.take(MAX_KEPT).associate { it.toPair() }
    val started =
        starts
            .filter { s ->
              val settled = snapshotWrittenAt > s.startedAt
              !(settled && now - s.startedAt > UNDO_WINDOW_MS) && now - s.startedAt < FORGET_AFTER_MS
            }
            .sortedByDescending { it.startedAt }
            .take(MAX_KEPT)
    return copy(stops = kept, keepGoing = goings, starts = started)
  }

  companion object {
    /** Undo Stop is offered this long after the tap (`kTimerUndoWindow`). */
    const val UNDO_WINDOW_MS = 15L * 60 * 1000

    /** A record older than this is gone whatever the snapshot says. */
    const val FORGET_AFTER_MS = 24L * 60 * 60 * 1000

    const val MAX_KEPT = 20

    fun parse(json: JSONObject?): TimerNotificationState {
      if (json == null) return TimerNotificationState()
      val stops = mutableListOf<StopRecord>()
      json.optJSONArray("stops")?.let { a ->
        for (i in 0 until a.length()) {
          val o = a.optJSONObject(i) ?: continue
          val timer = o.optJSONObject("timer")?.let(TimerBlock::timer) ?: continue
          val phase = runCatching { Phase.valueOf(o.optString("phase")) }.getOrDefault(Phase.OFFLINE)
          stops +=
              StopRecord(
                  id = o.optString("id", ""),
                  timer = timer,
                  stoppedAt = o.optLong("stoppedAt", 0),
                  phase = phase,
                  undoneAt = if (o.has("undoneAt")) o.optLong("undoneAt") else null,
              )
        }
      }
      val keepGoing = mutableMapOf<String, Long>()
      json.optJSONObject("keepGoing")?.let { k -> for (key in k.keys()) keepGoing[key] = k.optLong(key) }
      val starts = mutableListOf<StartRecord>()
      json.optJSONArray("starts")?.let { a ->
        for (i in 0 until a.length()) {
          val o = a.optJSONObject(i) ?: continue
          val timer = o.optJSONObject("timer")?.let(TimerBlock::timer) ?: continue
          val id = o.optString("id", "")
          if (id.isEmpty()) continue
          starts +=
              StartRecord(
                  id = id,
                  timer = timer,
                  startedAt = o.optLong("startedAt", 0),
                  refused = o.optBoolean("refused", false),
              )
        }
      }
      return TimerNotificationState(
          stops = stops,
          keepGoing = keepGoing,
          dismissed = json.optString("dismissed", "").ifEmpty { null },
          starts = starts,
      )
    }
  }
}
