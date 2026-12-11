package com.invoiceninja.admin.homewidgets

import android.content.Context
import java.util.UUID
import org.json.JSONObject

/**
 * The timer notification's taps, as the queued commands the app applies
 * (docs/timer-everywhere.md § Every timer command is a queued file), and
 * the notification's own record of them. Every function here runs on
 * [HomeWidgets.worker], so it never races a render or the channel's writes.
 */
object TimerActions {
  /** A `stop` for [timer], tapped at [at]. */
  fun stopCommand(id: String, userId: String, timer: TimerBlock.Timer, at: Long): JSONObject =
      base(id, "stop", userId, at)
          .put("companyId", timer.companyId)
          .put("taskId", timer.taskId)
          .put("runningSince", timer.runningSince)

  /** An `undoStop` for the session [stop] ended. */
  fun undoCommand(id: String, userId: String, stop: TimerNotificationState.StopRecord, at: Long): JSONObject =
      base(id, "undoStop", userId, at)
          .put("companyId", stop.timer.companyId)
          .put("taskId", stop.timer.taskId)
          .put("runningSince", stop.timer.runningSince)
          .put("stoppedAt", stop.stoppedAt)

  /** A `keepGoing` for [timer]'s session. */
  fun keepGoingCommand(id: String, userId: String, timer: TimerBlock.Timer, at: Long): JSONObject =
      base(id, "keepGoing", userId, at)
          .put("companyId", timer.companyId)
          .put("taskId", timer.taskId)
          .put("runningSince", timer.runningSince)

  private fun base(id: String, kind: String, userId: String, at: Long) =
      JSONObject().put("v", 1).put("id", id).put("kind", kind).put("userId", userId).put("at", at)

  /**
   * Stops [timers] at [at]: a `stop` command each (all at the same tap time,
   * so a Stop all is a batch), and a record each that the stopped card shows.
   * Returns whether any is for the active company — only those can be sent
   * now (the outbox is bound to the active company's token); the rest go
   * when the app opens on theirs.
   */
  fun stop(context: Context, timers: List<TimerBlock.Timer>, at: Long): Boolean {
    val snapshot = WidgetStore.readSnapshot(context) ?: return false
    if (!snapshot.signedIn || snapshot.userId.isEmpty() || timers.isEmpty()) return false
    var state = WidgetStore.readTimerState(context)
    var sendNow = false
    val records = mutableListOf<TimerNotificationState.StopRecord>()
    for (timer in timers) {
      val id = UUID.randomUUID().toString()
      WidgetStore.queueCommand(context, stopCommand(id, snapshot.userId, timer, at))
      val active = timer.companyId == snapshot.activeCompanyId
      sendNow = sendNow || active
      records +=
          TimerNotificationState.StopRecord(
              id = id,
              timer = timer,
              stoppedAt = at,
              phase = if (active) TimerNotificationState.Phase.SYNCING else TimerNotificationState.Phase.LATER,
          )
    }
    state = state.copy(stops = records + state.stops.filterNot { s -> records.any { it.timer.sessionKey == s.timer.sessionKey } })
    WidgetStore.writeTimerState(context, state)
    return sendNow
  }

  /**
   * Undo Stop for the records [ids] name, within the window: an `undoStop`
   * each, and the timer shown running again at once. Returns whether any can
   * be sent now, as [stop].
   */
  fun undo(context: Context, ids: List<String>, at: Long): Boolean {
    val snapshot = WidgetStore.readSnapshot(context) ?: return false
    if (!snapshot.signedIn || snapshot.userId.isEmpty()) return false
    val state = WidgetStore.readTimerState(context)
    var sendNow = false
    val stops =
        state.stops.map { s ->
          if (s.id !in ids || s.undoneAt != null || at - s.stoppedAt > TimerNotificationState.UNDO_WINDOW_MS) s
          else {
            WidgetStore.queueCommand(context, undoCommand(UUID.randomUUID().toString(), snapshot.userId, s, at))
            sendNow = sendNow || s.timer.companyId == snapshot.activeCompanyId
            s.copy(undoneAt = at)
          }
        }
    WidgetStore.writeTimerState(context, state.copy(stops = stops))
    return sendNow
  }

  /** Keep going: "Still on it?" goes now, and the app records it when it next runs. */
  fun keepGoing(context: Context, timer: TimerBlock.Timer, at: Long) {
    val snapshot = WidgetStore.readSnapshot(context) ?: return
    if (!snapshot.signedIn || snapshot.userId.isEmpty()) return
    WidgetStore.queueCommand(context, keepGoingCommand(UUID.randomUUID().toString(), snapshot.userId, timer, at))
    val state = WidgetStore.readTimerState(context)
    WidgetStore.writeTimerState(context, state.copy(keepGoing = state.keepGoing + (timer.sessionKey to at)))
  }

  /** The swipe-away (Android 14+): hidden until the running set [signature] names changes. */
  fun dismissed(context: Context, signature: String) {
    val state = WidgetStore.readTimerState(context)
    WidgetStore.writeTimerState(context, state.copy(dismissed = signature))
  }

  /** Where the records still syncing got to, once a drain has answered or given up. */
  fun settle(
      context: Context,
      phase: TimerNotificationState.Phase,
      notApplied: Set<String> = emptySet(),
  ) {
    val state = WidgetStore.readTimerState(context)
    if (state.stops.none { it.phase == TimerNotificationState.Phase.SYNCING }) return
    WidgetStore.writeTimerState(
        context,
        state.copy(
            stops =
                state.stops.map {
                  when {
                    it.phase != TimerNotificationState.Phase.SYNCING -> it
                    // Dropped by the app (the drain reply's `notApplied`).
                    it.id in notApplied -> it.copy(phase = TimerNotificationState.Phase.NOT_APPLIED)
                    else -> it.copy(phase = phase)
                  }
                },
        ),
    )
  }

  /** Whether anything tapped here is still waiting for a drain. */
  fun syncing(context: Context): Boolean =
      WidgetStore.readTimerState(context).stops.any { it.phase == TimerNotificationState.Phase.SYNCING }
}
