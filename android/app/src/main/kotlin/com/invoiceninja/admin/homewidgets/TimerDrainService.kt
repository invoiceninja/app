package com.invoiceninja.admin.homewidgets

import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.util.Log
import com.invoiceninja.admin.AppEngine

/**
 * Sends a Stop tapped in the timer notification (or on the wrist) at once —
 * decision D3 (docs/timer-everywhere.md § An Android Stop drains through the
 * app's one engine).
 *
 * A `shortService` (Android 14+; a plain foreground service before): it shows
 * the stopped card as its notification ("Syncing…"), borrows the app's one
 * engine ([AppEngine.beginDrain] — the live app's, or one started for this
 * with no UI) and calls `drainCommands` until the reply says `synced`. Dart
 * applies the queued commands through the outbox and sends the active
 * company's rows, nothing else. Offline or failing, it asks again a few times
 * inside the short service's three minutes, then the card says "Syncs when
 * online" and the outbox sends it later. `onTimeout` ends it the same way.
 *
 * Not exported. Started by [TimerActionReceiver], from a notification
 * action — the exemption that lets a background app start one — and by the
 * Quick Settings tile, which falls back to [WatchDrainJob] when Android
 * refuses it (`fallback`).
 */
class TimerDrainService : Service() {
  private val main = Handler(Looper.getMainLooper())

  /** Bumped by every ask and by the end; a reply to an older ask is ignored. */
  private var attempt = 0
  private var draining = false
  private var again = false
  private var startedAt = 0L
  private var retries = 0
  private var borrowed = false
  private var lastStartId = 0

  /** Stops the app dropped unapplied this drain (the reply's `notApplied`). */
  private val notApplied = mutableSetOf<String>()

  /** What the app said of each start (the reply's `results`): the tile's Resume. */
  private val results = mutableListOf<Any?>()

  override fun onBind(intent: Intent?): IBinder? = null

  override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
    lastStartId = startId
    // First, always: a started foreground service has seconds to say so.
    try {
      val notification = TimerNotifications.forService(this)
      if (Build.VERSION.SDK_INT >= 34) {
        startForeground(TimerNotifications.STOPPED_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_SHORT_SERVICE)
      } else {
        startForeground(TimerNotifications.STOPPED_ID, notification)
      }
      running = true
    } catch (e: Exception) {
      // Not allowed to run one now: the commands are queued, and the app
      // sends them when it next runs.
      Log.w(TAG, "Drain service not started", e)
      end(TimerNotificationState.Phase.LATER, force = true)
      return START_NOT_STICKY
    }
    if (draining) {
      // Another tap while this one runs: one more drain once it answers.
      again = true
    } else {
      draining = true
      startedAt = System.currentTimeMillis()
      retries = 0
      notApplied.clear()
      results.clear()
      main.postDelayed({ end(TimerNotificationState.Phase.OFFLINE) }, TOTAL_BUDGET_MS)
      ask()
    }
    return START_NOT_STICKY
  }

  private fun ask() {
    if (!draining) return
    val channel =
        try {
          if (!borrowed) {
            AppEngine.beginDrain(this)
            borrowed = true
          }
          AppEngine.channel()
        } catch (e: Throwable) {
          Log.w(TAG, "No engine for the drain", e)
          null
        } ?: return end(TimerNotificationState.Phase.LATER)
    val mine = ++attempt
    // A launch for the drain is still booting until Dart answers: the call
    // waits in the channel's buffer meanwhile, or is answered with null.
    channel.drain { reply -> if (mine == attempt) answered(reply) }
  }

  private fun answered(reply: Map<*, *>?) {
    if (!draining) return
    val elapsed = System.currentTimeMillis() - startedAt
    if (reply == null) {
      // Dart isn't listening yet.
      if (elapsed > BOOT_BUDGET_MS) return end(TimerNotificationState.Phase.OFFLINE)
      main.postDelayed({ ask() }, NOT_READY_RETRY_MS)
      return
    }
    if (reply["signedIn"] != true) return end(TimerNotificationState.Phase.LATER)
    // Told once by the app, so kept for whichever reply ends the drain.
    (reply["notApplied"] as? List<*>)?.forEach { if (it is String) notApplied += it }
    (reply["results"] as? List<*>)?.let { results.addAll(it) }
    if (again) {
      again = false
      return ask()
    }
    if (synced(reply)) return end(TimerNotificationState.Phase.SYNCED)
    val wait = RETRY_MS.getOrNull(retries++)
    if (wait == null || elapsed + wait > TOTAL_BUDGET_MS - END_MARGIN_MS) {
      return end(TimerNotificationState.Phase.OFFLINE)
    }
    // Still "Syncing…": offline now may be online in a moment.
    main.postDelayed({ ask() }, wait)
  }

  /**
   * Whether everything the taps asked for reached the server. `waiting`
   * also counts commands for another company, which wait for a switch however
   * well this went, so those are left out.
   */
  private fun synced(reply: Map<*, *>): Boolean {
    if (reply["synced"] == true) return true
    val unsent = (reply["unsent"] as? Number)?.toInt() ?: return false
    val waiting = (reply["waiting"] as? Number)?.toInt() ?: return false
    if (unsent != 0) return false
    val snapshot = WidgetStore.readSnapshot(this) ?: return false
    return waiting <= WidgetStore.queuedElsewhere(this, snapshot.activeCompanyId)
  }

  /** The card stays, now saying where the stop got to; the engine is given back. */
  private fun end(phase: TimerNotificationState.Phase, force: Boolean = false) {
    // Once per drain: the budget timer, a reply and onTimeout can all get here.
    if (!draining && !force) return
    draining = false
    again = false
    attempt++
    main.removeCallbacksAndMessages(null)
    val app = applicationContext
    val startId = lastStartId
    val dropped = notApplied.toSet()
    val answered = results.toList()
    HomeWidgets.worker.execute {
      TimerActions.settle(app, phase, dropped)
      TimerActions.startsAnswered(app, answered)
      main.post {
        if (draining) return@post // a new tap started another drain meanwhile
        running = false
        if (Build.VERSION.SDK_INT >= 33) {
          stopForeground(STOP_FOREGROUND_DETACH)
        } else {
          @Suppress("DEPRECATION") stopForeground(false)
        }
        giveBack()
        HomeWidgets.worker.execute {
          TimerNotifications.update(app)
          HomeWidgets.update(app, setOf(HomeWidgets.KIND_TIMER))
        }
        // Only if no tap has started it again since.
        stopSelf(startId)
      }
    }
  }

  private fun giveBack() {
    if (!borrowed) return
    borrowed = false
    AppEngine.drainDone()
  }

  /** Android 14: a short service's time is up, and it must stop within seconds. */
  override fun onTimeout(startId: Int) = end(TimerNotificationState.Phase.OFFLINE)

  /** Android 15's form of the same. */
  override fun onTimeout(startId: Int, fgsType: Int) = end(TimerNotificationState.Phase.OFFLINE)

  override fun onDestroy() {
    running = false
    draining = false
    main.removeCallbacksAndMessages(null)
    giveBack()
    super.onDestroy()
  }

  companion object {
    private const val TAG = "TimerDrainService"

    /** Whether it holds the stopped card as its own notification — not to be cancelled. */
    @Volatile var running = false

    private const val NOT_READY_RETRY_MS = 500L

    /** A launch for the drain opens the store and restores the session in this. */
    private const val BOOT_BUDGET_MS = 40_000L

    /** Waits before asking again while the reply says not synced. */
    private val RETRY_MS = listOf(10_000L, 25_000L, 45_000L)

    /** Inside a short service's three minutes. */
    private const val TOTAL_BUDGET_MS = 160_000L
    private const val END_MARGIN_MS = 10_000L

    /**
     * Starts the drain. [fallback] (the Quick Settings tile): when Android
     * refuses the foreground service, the expedited job the watch uses
     * borrows the engine instead, so a tap still syncs soon.
     */
    fun start(context: Context, fallback: Boolean = false) {
      try {
        context.startForegroundService(Intent(context, TimerDrainService::class.java))
      } catch (e: Exception) {
        // Refused (a background start the system didn't allow): the queued
        // commands go when the app next runs — at once if it is running.
        Log.w(TAG, "Drain service not started", e)
        HomeWidgets.worker.execute {
          TimerActions.settle(context, TimerNotificationState.Phase.LATER)
          TimerNotifications.update(context)
        }
        HomeWidgetsChannel.active?.notifyCommandsQueued()
        if (fallback) {
          runCatching { WatchRelay.scheduleDrain(context) }
              .onFailure { Log.w(TAG, "Drain job not scheduled", it) }
        }
      }
    }
  }
}
