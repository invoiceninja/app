package com.invoiceninja.admin.homewidgets

import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Handler
import android.os.Looper
import android.util.Log
import org.json.JSONArray

/**
 * The timer notification's buttons — Stop, Stop all, Keep going, Undo — and
 * its swipe-away and re-render alarm (docs/timer-everywhere.md).
 *
 * **Not exported**, as the widgets' Stop receiver: only this app's own
 * PendingIntents reach it, so a stop can't be forged. A tap writes the queued
 * command and redraws at once ("Syncing"), here, before anything else can
 * fail; then a Stop or an Undo for the active company starts
 * [TimerDrainService], which sends it through the app's one engine (D3). A
 * bridged Wear OS notification fires the same intents.
 */
class TimerActionReceiver : BroadcastReceiver() {
  override fun onReceive(context: Context, intent: Intent) {
    val action = intent.action ?: return
    if (action !in ACTIONS) return
    val at = System.currentTimeMillis()
    val app = context.applicationContext
    val pending = goAsync()
    HomeWidgets.worker.execute {
      var drain = false
      try {
        when (action) {
          ACTION_STOP -> {
            val timers = timers(intent.getStringExtra(EXTRA_TIMERS))
            drain = TimerActions.stop(app, timers, at)
          }
          ACTION_UNDO -> {
            val ids = intent.getStringArrayExtra(EXTRA_IDS)?.toList().orEmpty()
            drain = TimerActions.undo(app, ids, at)
          }
          ACTION_KEEP_GOING ->
              timers(intent.getStringExtra(EXTRA_TIMERS)).firstOrNull()?.let { TimerActions.keepGoing(app, it, at) }
          ACTION_DISMISSED -> intent.getStringExtra(EXTRA_SIGNATURE)?.let { TimerActions.dismissed(app, it) }
          ACTION_TICK -> Unit
        }
        TimerNotifications.update(app)
        if (action == ACTION_STOP || action == ACTION_UNDO) {
          // The Timer widget shows a queued stop as stopped already.
          HomeWidgets.update(app, setOf(HomeWidgets.KIND_TIMER))
        }
      } catch (e: Throwable) {
        Log.w("TimerNotifications", "Timer action $action not handled", e)
      } finally {
        if (drain) {
          Handler(Looper.getMainLooper()).post {
            TimerDrainService.start(app)
            pending.finish()
          }
        } else {
          pending.finish()
        }
      }
    }
  }

  companion object {
    private const val PREFIX = "com.invoiceninja.admin.timer."
    const val ACTION_STOP = PREFIX + "STOP"
    const val ACTION_UNDO = PREFIX + "UNDO"
    const val ACTION_KEEP_GOING = PREFIX + "KEEP_GOING"
    const val ACTION_DISMISSED = PREFIX + "DISMISSED"
    const val ACTION_TICK = PREFIX + "TICK"
    private val ACTIONS = setOf(ACTION_STOP, ACTION_UNDO, ACTION_KEEP_GOING, ACTION_DISMISSED, ACTION_TICK)

    private const val EXTRA_TIMERS = "timers"
    private const val EXTRA_IDS = "ids"
    private const val EXTRA_SIGNATURE = "signature"

    private fun timers(json: String?): List<TimerBlock.Timer> {
      val array = runCatching { JSONArray(json ?: "[]") }.getOrNull() ?: return emptyList()
      return (0 until array.length()).mapNotNull { array.optJSONObject(it)?.let(TimerBlock::timer) }
    }

    private fun broadcast(context: Context, action: String, code: Int, extras: Intent.() -> Unit): PendingIntent =
        PendingIntent.getBroadcast(
            context,
            code,
            Intent(context, TimerActionReceiver::class.java).setAction(action).apply(extras),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

    /** Stop for [timers] — one, or a Stop all. [slot] keeps each button's intent its own. */
    fun stop(context: Context, timers: List<TimerBlock.Timer>, slot: Int): PendingIntent =
        broadcast(context, ACTION_STOP, 7310 + slot) {
          putExtra(EXTRA_TIMERS, JSONArray().apply { timers.forEach { put(it.toJson()) } }.toString())
        }

    fun keepGoing(context: Context, timer: TimerBlock.Timer): PendingIntent =
        broadcast(context, ACTION_KEEP_GOING, 7320) {
          putExtra(EXTRA_TIMERS, JSONArray().put(timer.toJson()).toString())
        }

    fun undo(context: Context, ids: List<String>): PendingIntent =
        broadcast(context, ACTION_UNDO, 7330) { putExtra(EXTRA_IDS, ids.toTypedArray()) }

    fun dismissed(context: Context, signature: String): PendingIntent =
        broadcast(context, ACTION_DISMISSED, 7340) { putExtra(EXTRA_SIGNATURE, signature) }

    fun tick(context: Context): PendingIntent = broadcast(context, ACTION_TICK, 7350) {}
  }
}
