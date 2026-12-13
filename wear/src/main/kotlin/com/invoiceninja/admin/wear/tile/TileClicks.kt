package com.invoiceninja.admin.wear.tile

import androidx.wear.protolayout.ActionBuilders
import androidx.wear.protolayout.ModifiersBuilders
import androidx.wear.protolayout.modifiers.clickable
import com.invoiceninja.admin.wear.Wrist
import com.invoiceninja.admin.wear.contract.RecentTask
import com.invoiceninja.admin.wear.model.StartRow
import com.invoiceninja.admin.wear.model.StoppedView
import com.invoiceninja.admin.wear.model.TimerView
import com.invoiceninja.admin.wear.model.WristState

/**
 * The tile's buttons queue commands directly (DESIGN § Complications): each
 * is a load action whose id names what was tapped, read back on the next
 * tile request and turned into the same tap the app makes, stamped then. A
 * tap that no longer matches the state (the timer stopped elsewhere, the
 * start no longer offered, Undo inside its 800 ms) does nothing.
 */
object TileClicks {
  private const val SEP = "|"

  fun stop(t: TimerView) = load("stop", t.companyId, t.taskId, "${t.runningSince}")

  fun cancel(t: TimerView) = load("cancel", t.companyId, t.taskId, "${t.runningSince}")

  fun keepGoing(t: TimerView) = load("keep", t.companyId, t.taskId, "${t.runningSince}")

  fun start(r: RecentTask) = load("start", r.companyId, r.taskId)

  fun undo(s: StoppedView) = load("undo", s.actionId)

  /** A tap that only redraws (Undo before it is armed). */
  fun refresh() = load("refresh")

  private fun load(vararg parts: String): ModifiersBuilders.Clickable =
      clickable(ActionBuilders.LoadAction.Builder().build(), parts.joinToString(SEP))

  /** What [id] asks for, applied as a tap at [now]. Returns whether anything was sent. */
  fun handle(wrist: Wrist, id: String?, now: Long): Boolean {
    if (id.isNullOrEmpty()) return false
    val parts = id.split(SEP)
    val state = wrist.state(now) as? WristState.Ready ?: return false
    fun timer(): TimerView? =
        state.running.firstOrNull {
          parts.size >= 4 && it.companyId == parts[1] && it.taskId == parts[2] && "${it.runningSince}" == parts[3]
        }
    val action =
        when (parts[0]) {
          "stop" -> timer()?.takeIf { it.canStop }?.let { wrist.taps.stop(state.userId, now, it) }
          "cancel" -> timer()?.takeIf { it.wristStart != null }?.let { wrist.taps.cancel(state.userId, now, it) }
          "keep" -> timer()?.let { wrist.taps.keepGoing(state.userId, now, it) }
          "start" ->
              state.starts
                  .firstOrNull { it.recent.companyId == parts.getOrNull(1) && it.recent.taskId == parts.getOrNull(2) }
                  ?.let { row ->
                    val offered =
                        when (row) {
                          is StartRow.Plain -> now < row.wristUntil
                          is StartRow.ResumeLast -> row.startable
                          else -> false
                        }
                    if (offered && state.running.isEmpty()) wrist.taps.start(state.userId, now, row.recent) else null
                  }
          "undo" ->
              state.stopped
                  ?.takeIf { it.actionId == parts.getOrNull(1) && now >= it.undoArmedAt && now < it.undoUntil }
                  ?.let { stopped ->
                    wrist.taps.undoStop(state.userId, now, stopped) { item ->
                      wrist.store.actions
                          .firstOrNull { it.id == stopped.actionId }
                          ?.effects
                          ?.filterIsInstance<com.invoiceninja.admin.wear.model.Effect.Stop>()
                          ?.firstOrNull { it.task.taskId == item.taskId }
                          ?.info ?: com.invoiceninja.admin.wear.model.TimerInfo(item.title, item.client)
                    }
                  }
          else -> null
        } ?: return false
    wrist.tap(action)
    return true
  }
}
