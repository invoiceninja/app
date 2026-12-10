package com.invoiceninja.admin

import android.content.Context
import android.os.Looper
import android.util.Log
import com.invoiceninja.admin.homewidgets.HomeWidgetsChannel
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor

/**
 * The app's one Flutter engine (docs/timer-everywhere.md § An Android Stop
 * drains through the app's one engine). [MainActivity] adopts it
 * ([forActivity]), and the timer notification's short service borrows it for
 * a drain ([beginDrain]) — never a second engine, which would open the local
 * store a second time in the same process.
 *
 * - **Started by the activity**: Dart runs as it always has (the activity's
 *   delegate executes the entrypoint).
 * - **Started for a drain**, with no activity: Dart runs with [DRAIN_ARG], and
 *   `main.dart` holds back its foreground work (the `/refresh`, the realtime
 *   socket, the statics warm-up, the UI) until an activity attaches and the
 *   app resumes.
 *
 * The engine lives while an activity holds it or a drain runs: the last one
 * out destroys it, as the activity used to destroy its own — except across a
 * configuration change, where the next activity adopts it. Main thread only.
 */
object AppEngine {
  /** Same as `kTimerDrainLaunchArg` (`lib/app/background_launch.dart`). */
  const val DRAIN_ARG = "--timer-drain"

  private const val TAG = "AppEngine"

  private var engine: FlutterEngine? = null
  private var channel: HomeWidgetsChannel? = null
  private var activities = 0
  private var drains = 0

  /** The engine for [MainActivity] to show; its delegate starts Dart if a drain hasn't. */
  fun forActivity(context: Context): FlutterEngine {
    checkMain()
    activities++
    return engine ?: create(context)
  }

  /**
   * The activity is gone. Unless it is only being recreated, the engine goes
   * with it — once no drain needs it.
   */
  fun activityGone(changingConfigurations: Boolean) {
    checkMain()
    activities = (activities - 1).coerceAtLeast(0)
    if (!changingConfigurations) destroyIfIdle()
  }

  /**
   * Holds the engine for a drain, starting one (Dart with [DRAIN_ARG]) if
   * nothing runs. Pair with [drainDone].
   */
  fun beginDrain(context: Context) {
    checkMain()
    drains++
    val e = engine ?: create(context)
    if (!e.dartExecutor.isExecutingDart) {
      e.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint.createDefault(), listOf(DRAIN_ARG))
    }
  }

  /** The running engine's home-widgets channel, or null when there is none. */
  fun channel(): HomeWidgetsChannel? {
    checkMain()
    return channel
  }

  fun drainDone() {
    checkMain()
    drains = (drains - 1).coerceAtLeast(0)
    destroyIfIdle()
  }

  private fun create(context: Context): FlutterEngine {
    val e = FlutterEngine(context.applicationContext)
    engine = e
    // Engine-scoped, not activity-scoped: a drain launch has no activity,
    // and both the snapshot's writes and the drain go through it.
    channel = HomeWidgetsChannel(context, e.dartExecutor.binaryMessenger)
    e.addEngineLifecycleListener(
        object : FlutterEngine.EngineLifecycleListener {
          override fun onPreEngineRestart() {}

          override fun onEngineWillDestroy() {
            if (engine === e) {
              channel?.dispose()
              channel = null
              engine = null
            }
          }
        },
    )
    return e
  }

  private fun destroyIfIdle() {
    if (activities > 0 || drains > 0) return
    val e = engine ?: return
    Log.i(TAG, "No activity and no drain: destroying the engine")
    e.destroy()
  }

  private fun checkMain() {
    check(Looper.myLooper() == Looper.getMainLooper()) { "AppEngine is main-thread only" }
  }
}
