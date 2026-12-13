package com.invoiceninja.admin.wear.notify

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.ComponentName
import android.util.Log
import androidx.wear.tiles.TileService
import androidx.wear.watchface.complications.datasource.ComplicationDataSourceUpdateRequester
import com.invoiceninja.admin.wear.Surfaces
import com.invoiceninja.admin.wear.Wrist
import com.invoiceninja.admin.wear.complication.TimerComplicationService
import com.invoiceninja.admin.wear.model.NextChange
import com.invoiceninja.admin.wear.model.WristState
import com.invoiceninja.admin.wear.tile.TimerTileService
import java.time.ZoneId

/**
 * Everything outside the app follows the state: the tile and the
 * complications are asked to redraw when what they show changes, the
 * notifications are posted or taken down, and one alarm is set for the next
 * state change. Nothing here buzzes (only the watch's own refusal notice).
 */
object WristSurfaces : Surfaces {
  @Volatile private var lastSignature: String? = null

  override fun refresh(wrist: Wrist, state: WristState, now: Long) {
    synchronized(this) {
      val context = wrist.context
      val signature = signature(state, now)
      if (signature != lastSignature) {
        lastSignature = signature
        try {
          TileService.getUpdater(context).requestUpdate(TimerTileService::class.java)
          ComplicationDataSourceUpdateRequester.create(
                  context,
                  ComponentName(context, TimerComplicationService::class.java),
              )
              .requestUpdateAll()
        } catch (e: Exception) {
          Log.w(TAG, "Tile or complications not updated", e)
        }
      }
      WristNotifier.update(wrist, state, now)
      schedule(wrist, state, now)
    }
  }

  /** What the tile and complications show, minus the ticking clocks. */
  internal fun signature(state: WristState, now: Long): String =
      when (state) {
        is WristState.Ready ->
            buildString {
              append("ready|").append(state.names).append(state.faceNames).append('|')
              state.running.forEach {
                append(it.taskId).append('@').append(it.runningSince).append(':')
                append(it.title).append(':').append(it.wristStart?.where).append(':')
                append(it.stillOnItAt?.let { at -> now >= at }).append(';')
              }
              append('|').append(state.stopped?.actionId).append(state.stopped?.where)
              append('|').append(state.stopped?.let { now >= it.undoArmedAt })
              append('|').append(state.starts.joinToString { it.recent.taskId + it::class.simpleName })
              append('|').append(state.waiting).append('|').append(state.todaySeconds / 60)
            }
        else -> state.toString()
      }

  private fun schedule(wrist: Wrist, state: WristState, now: Long) {
    val context = wrist.context
    val alarms = context.getSystemService(AlarmManager::class.java) ?: return
    val pending =
        PendingIntent.getBroadcast(
            context,
            1,
            WristReceiver.intent(context, WristReceiver.ACTION_TICK),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
    val next = NextChange.after(state, now, ZoneId.systemDefault())
    if (next == null) {
      alarms.cancel(pending)
    } else {
      alarms.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, next + 500, pending)
    }
  }

  private const val TAG = "WristSurfaces"
}
