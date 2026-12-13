package com.invoiceninja.admin.wear.tile

import androidx.wear.protolayout.ActionBuilders
import androidx.wear.protolayout.ModifiersBuilders
import androidx.wear.protolayout.modifiers.clickable
import com.invoiceninja.admin.wear.Wrist
import com.invoiceninja.admin.wear.contract.RecentTask
import com.invoiceninja.admin.wear.model.Effect
import com.invoiceninja.admin.wear.model.NextChange
import com.invoiceninja.admin.wear.model.StartRow
import com.invoiceninja.admin.wear.model.StoppedView
import com.invoiceninja.admin.wear.model.TimerInfo
import com.invoiceninja.admin.wear.model.TimerView
import com.invoiceninja.admin.wear.model.WristAction
import com.invoiceninja.admin.wear.model.WristState

/**
 * The tile's buttons queue commands directly (DESIGN § Complications): each
 * is a load action whose id names what was tapped and the render it was
 * drawn in, read back on the next tile request and turned into the same tap
 * the app makes, stamped then. A tap that no longer matches the state (the
 * timer stopped elsewhere, the start no longer offered, Cancel past its
 * window, Undo inside its 800 ms) does nothing, and an id already handled
 * (the host reports the last click on later requests too) is never sent
 * twice.
 */
object TileClicks {
  private const val SEP = "|"

  fun stop(t: TimerView, render: Long) = load(render, "stop", t.companyId, t.taskId, "${t.runningSince}")

  fun cancel(t: TimerView, render: Long) = load(render, "cancel", t.companyId, t.taskId, "${t.runningSince}")

  fun keepGoing(t: TimerView, render: Long) = load(render, "keep", t.companyId, t.taskId, "${t.runningSince}")

  fun start(r: RecentTask, render: Long) = load(render, "start", r.companyId, r.taskId)

  fun undo(s: StoppedView, render: Long) = load(render, "undo", s.actionId)

  /** A tap that only redraws (Undo before it is armed). */
  fun refresh(render: Long) = load(render, "refresh")

  private fun load(render: Long, vararg parts: String): ModifiersBuilders.Clickable =
      clickable(ActionBuilders.LoadAction.Builder().build(), (parts.toList() + "r$render").joinToString(SEP))

  /** What [id] asks for, applied as a tap at [now]. Returns whether anything was sent. */
  fun handle(wrist: Wrist, id: String?, now: Long): Boolean {
    if (id.isNullOrEmpty() || id == wrist.store.lastTileClick) return false
    wrist.store.lastTileClick = id
    val actions =
        try {
          actions(wrist, id.split(SEP), now)
        } catch (e: Exception) {
          emptyList()
        }
    if (actions.isEmpty()) return false
    wrist.tap(actions)
    return true
  }

  private fun actions(wrist: Wrist, parts: List<String>, now: Long): List<WristAction> {
    val state = wrist.state(now) as? WristState.Ready ?: return emptyList()
    fun timer(): TimerView? =
        state.running.firstOrNull {
          parts.size >= 4 && it.companyId == parts[1] && it.taskId == parts[2] && "${it.runningSince}" == parts[3]
        }
    val one: WristAction? =
        when (parts[0]) {
          "stop" -> timer()?.takeIf { it.canStop }?.let { wrist.taps.stop(state.userId, now, it) }
          "cancel" ->
              timer()
                  ?.takeIf { t -> t.wristStart?.let { now - it.at in 0 until NextChange.WRONG_TASK_MS } == true }
                  ?.let { wrist.taps.cancel(state.userId, now, it) }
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
              return state.stopped
                  ?.takeIf { it.actionId == parts.getOrNull(1) && now >= it.undoArmedAt && now < it.undoUntil }
                  ?.let { stopped ->
                    wrist.taps.undoStop(state.userId, now, stopped) { item ->
                      wrist.store.actions
                          .firstOrNull { it.id == stopped.actionId }
                          ?.effects
                          ?.filterIsInstance<Effect.Stop>()
                          ?.firstOrNull { it.task.taskId == item.taskId }
                          ?.info ?: TimerInfo(item.title, item.client)
                    }
                  }
                  .orEmpty()
          else -> null
        }
    return listOfNotNull(one)
  }
}
