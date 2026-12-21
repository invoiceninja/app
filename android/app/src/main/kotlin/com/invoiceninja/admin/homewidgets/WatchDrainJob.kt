package com.invoiceninja.admin.homewidgets

import android.app.job.JobParameters
import android.app.job.JobService
import android.os.Handler
import android.os.Looper
import android.util.Log
import com.invoiceninja.admin.AppEngine

/**
 * Sends a command from the Wear OS app at once (decision D2;
 * docs/watch-apps.md): an expedited job — a Data Layer listener may not start
 * a foreground service — that borrows the app's one engine ([AppEngine], the
 * live app's or one started for this with `--timer-drain`) and asks Dart's
 * `drainCommands` once Dart answers. The reply (`{signedIn, synced, waiting,
 * unsent, results}`) goes back to the watch through the store plugin, which
 * is how "Saved to Invoice Ninja" and a refused span reach the wrist even
 * though a drain launch writes no snapshot.
 *
 * Also the Quick Settings tile's fallback when Android refuses it the drain's
 * foreground service ([TimerDrainService.start]): what the reply says of the
 * tile's starts and of the Stops left for later is recorded for the
 * notification and the tile, and the reply
 * goes to the watch as every drain's does (it reads only its own ids).
 *
 * Not exported; `BIND_JOB_SERVICE` only. Scheduled by [WatchRelay.scheduleDrain].
 */
class WatchDrainJob : JobService() {
  private val main = Handler(Looper.getMainLooper())
  private var params: JobParameters? = null
  private var borrowed = false
  private var startedAt = 0L

  override fun onStartJob(params: JobParameters): Boolean {
    this.params = params
    startedAt = System.currentTimeMillis()
    WatchRelay.drainGate.started()
    main.post { ask() }
    return true
  }

  private fun ask() {
    // The system stopped the job: nothing borrows the engine again (the
    // rescheduled run drains what is left).
    if (params == null) return
    val channel =
        try {
          if (!borrowed) {
            AppEngine.beginDrain(this)
            borrowed = true
          }
          AppEngine.channel()
        } catch (e: Throwable) {
          Log.w(TAG, "No engine for the watch drain", e)
          null
        } ?: return finish(null)
    channel.drain { reply ->
      if (params == null) {
        // Stopped while this drain ran: what it applied is still answered.
        if (reply != null) send(reply)
        return@drain
      }
      if (reply == null && System.currentTimeMillis() - startedAt < BOOT_BUDGET_MS) {
        // Dart is still booting: the call waits in the buffer, or is answered null.
        main.postDelayed({ ask() }, NOT_READY_RETRY_MS)
      } else if (reply != null && WatchRelay.drainGate.takeAgain()) {
        // A command came in while this drain ran: one more, same engine.
        ask()
      } else {
        finish(reply)
      }
    }
  }

  private fun finish(reply: Map<*, *>?) {
    val app = applicationContext
    send(reply)
    giveBack()
    params?.let { jobFinished(it, false) }
    params = null
    // One came in between the last drain and the end: a new run for it.
    if (WatchRelay.drainGate.finished()) WatchRelay.scheduleDrain(app, afterRun = true)
  }

  private fun send(reply: Map<*, *>?) {
    val app = applicationContext
    val out = WatchRelay.drainReply(reply)
    HomeWidgets.worker.execute {
      WatchRelay.sendReply(app, out, null)
      runCatching {
        TimerActions.startsAnswered(app, reply?.get("results") as? List<*>)
        TimerActions.laterAnswered(app, reply)
      }
      TimerNotifications.update(app)
    }
  }

  private fun giveBack() {
    if (!borrowed) return
    borrowed = false
    AppEngine.drainDone()
  }

  /** The system stopped the job (its time, or quota): try again later. */
  override fun onStopJob(params: JobParameters): Boolean {
    main.removeCallbacksAndMessages(null)
    WatchRelay.drainGate.stopped()
    giveBack()
    this.params = null
    return true
  }

  companion object {
    private const val TAG = "WatchDrainJob"
    private const val NOT_READY_RETRY_MS = 500L
    private const val BOOT_BUDGET_MS = 40_000L
  }
}
