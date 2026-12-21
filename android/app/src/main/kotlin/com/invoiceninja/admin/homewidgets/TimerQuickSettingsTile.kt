package com.invoiceninja.admin.homewidgets

import android.app.PendingIntent
import android.content.Context
import android.graphics.drawable.Icon
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService
import android.util.Log
import com.invoiceninja.admin.R

/**
 * The Quick Settings tile "Task timer" (docs/timer-everywhere.md § The Quick
 * Settings tile): one tap stops the running timer, or resumes the last task,
 * through the same queued commands and the same one-engine drain as the
 * notification's Stop and Siri's Start. It never holds a token and never
 * touches the network or the store; it decides from the snapshot's `timer`
 * block and the notification's own record of its taps ([TimerTileModel]).
 *
 * Not the Wear OS app's watch tile (`wear/.../TimerTileService.kt`), a
 * different thing. A passive tile, never `ACTIVE_TILE`: an active tile isn't
 * bound when the shade opens, so it would show a name drawn while unlocked on
 * the Lock Screen. This one is drawn at every `onStartListening`, from the
 * files and the lock state then, after its own taps while the shade is open,
 * and left nameless at `onStopListening` (the state the system keeps).
 *
 * Exported, as every tile is, but only to the system UI: the manifest
 * requires `BIND_QUICK_SETTINGS_TILE`, which only the system holds.
 */
class TimerQuickSettingsTile : TileService() {
  private val main = Handler(Looper.getMainLooper())

  override fun onTileAdded() {
    super.onTileAdded()
    added(true)
  }

  override fun onTileRemoved() {
    super.onTileRemoved()
    added(false)
  }

  /**
   * The block is filled while the tile is added, as for a watch (decision
   * A3): the app rebuilds it at once if it runs, else at its next run.
   */
  private fun added(on: Boolean) {
    val app = applicationContext
    HomeWidgets.worker.execute {
      runCatching { if (WidgetStore.setTileAdded(app, on)) HomeWidgetsChannel.active?.notifyWidgetsChanged() }
          .onFailure { Log.w(TAG, "Tile state not recorded", it) }
    }
  }

  /** Between onStartListening and onStopListening: the shade shows it. */
  private var listening = false

  /** The subtitle as a locked phone shows it, for [onStopListening]. */
  private var nameless: String? = null

  override fun onStartListening() {
    super.onStartListening()
    listening = true
    val app = applicationContext
    HomeWidgets.worker.execute {
      // Listening means added, whatever was recorded (app data cleared, a
      // restore): the block must be filled for it.
      runCatching { if (WidgetStore.setTileAdded(app, true)) HomeWidgetsChannel.active?.notifyWidgetsChanged() }
    }
    redraw()
  }

  /**
   * The system keeps the last state drawn and shows it when the shade next
   * opens, the Lock Screen's included, until this binds again: it keeps none
   * that names a task.
   */
  override fun onStopListening() {
    listening = false
    val subtitle = nameless
    val t = qsTile
    if (subtitle != null && t != null && Build.VERSION.SDK_INT >= 29 && t.subtitle != subtitle) {
      t.subtitle = subtitle
      runCatching { t.updateTile() }
    }
    super.onStopListening()
  }

  /** Draws from the files and the lock state now, while the shade shows it. */
  private fun redraw() {
    if (!listening) return
    val locked = isLocked
    val app = applicationContext
    HomeWidgets.worker.execute {
      val tiles =
          runCatching {
                val now = System.currentTimeMillis()
                TimerTile.model(app, locked, now).tile() to
                    TimerTile.model(app, locked = true, now = now).tile().subtitle
              }
              .onFailure { Log.w(TAG, "Tile not drawn", it) }
              .getOrNull() ?: return@execute
      main.post {
        nameless = tiles.second
        if (listening) draw(tiles.first)
      }
    }
  }

  private fun draw(tile: TimerTileModel.Tile) {
    val t = qsTile ?: return
    t.state = if (tile.active) Tile.STATE_ACTIVE else Tile.STATE_INACTIVE
    t.icon = Icon.createWithResource(this, if (tile.active) R.drawable.ic_stat_ninja else R.drawable.ic_tile_ninja_doze)
    t.label = getString(R.string.tile_task_timer)
    if (Build.VERSION.SDK_INT >= 29) t.subtitle = tile.subtitle
    if (Build.VERSION.SDK_INT >= 30) {
      t.stateDescription =
          getString(
              when (tile.says) {
                TimerTileModel.Says.STOPS -> R.string.tile_state_stops
                TimerTileModel.Says.RESUMES -> R.string.tile_state_resumes
                TimerTileModel.Says.OPENS -> R.string.tile_state_opens
              },
          )
    }
    t.updateTile()
  }

  override fun onClick() {
    super.onClick()
    val locked = isLocked
    val at = System.currentTimeMillis()
    val app = applicationContext
    HomeWidgets.worker.execute {
      val tap =
          runCatching { TimerTile.model(app, locked, at).tile().tap }
              .onFailure { Log.w(TAG, "Tile tap not decided", it) }
              .getOrNull() ?: TimerTileModel.Tap.OpenApp
      // The kind only: a task's name never goes to the log. Spelled out,
      // since R8 renames the classes (the launch smoke reads this line).
      val kind =
          when (tap) {
            is TimerTileModel.Tap.Stop -> "Stop"
            is TimerTileModel.Tap.Resume -> "Resume"
            is TimerTileModel.Tap.Open -> "Open"
            TimerTileModel.Tap.OpenApp -> "OpenApp"
            TimerTileModel.Tap.Ignore -> "Ignore"
          }
      Log.i(TAG, "Tile tapped: $kind")
      when (tap) {
        is TimerTileModel.Tap.Stop -> {
          // As the notification's Stop, with no unlock (Hillel's call): a
          // stop only ends the clock, and Undo is the notification's.
          val send =
              runCatching { TimerActions.stop(app, tap.timers, at) }
                  .onFailure { Log.w(TAG, "Tile Stop not queued", it) }
                  .getOrDefault(false)
          TimerNotifications.update(app)
          runCatching { HomeWidgets.update(app, setOf(HomeWidgets.KIND_TIMER)) }
          main.post {
            if (send) TimerDrainService.start(app, fallback = true)
            redraw()
          }
        }
        is TimerTileModel.Tap.Resume ->
            main.post {
              // A start needs the phone unlocked (as the iPhone's Control).
              if (locked) unlockAndRun { resume() } else resume()
            }
        is TimerTileModel.Tap.Open ->
            main.post { open(HomeWidgets.linkIntent(app, tap.route, tap.companyId), locked) }
        TimerTileModel.Tap.OpenApp -> main.post { open(HomeWidgets.openAppIntent(app), locked) }
        TimerTileModel.Tap.Ignore -> main.post { redraw() }
      }
    }
  }

  /** The Resume, decided again: the unlock may have taken a while. */
  private fun resume() {
    val app = applicationContext
    val at = System.currentTimeMillis()
    HomeWidgets.worker.execute {
      val tap = runCatching { TimerTile.model(app, false, at).tile().tap }.getOrNull()
      if (tap !is TimerTileModel.Tap.Resume) {
        main.post { redraw() }
        return@execute
      }
      val send =
          runCatching { TimerActions.quickStart(app, tap.recent, at) }
              .onFailure { Log.w(TAG, "Tile Resume not queued", it) }
              .getOrDefault(false)
      TimerNotifications.update(app)
      main.post {
        if (send) TimerDrainService.start(app, fallback = true)
        redraw()
      }
    }
  }

  /**
   * Opens the app and closes the shade; a locked phone unlocks first (below
   * Android 14 the Intent form would start it behind the keyguard unasked).
   */
  private fun open(intent: android.content.Intent, locked: Boolean) {
    if (locked) unlockAndRun { open(intent, locked = false) } else start(intent)
  }

  private fun start(intent: android.content.Intent) {
    try {
      if (Build.VERSION.SDK_INT >= 34) {
        startActivityAndCollapse(
            PendingIntent.getActivity(
                this,
                REQUEST_OPEN,
                intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            ),
        )
      } else {
        @Suppress("DEPRECATION") startActivityAndCollapse(intent)
      }
    } catch (e: Exception) {
      Log.w(TAG, "Tile could not open the app", e)
    }
  }

  companion object {
    private const val TAG = "TimerQuickSettingsTile"
    private const val REQUEST_OPEN = 7370
  }
}

/** The tile's model from the files. */
object TimerTile {
  fun model(context: Context, locked: Boolean, now: Long = System.currentTimeMillis()): TimerTileModel =
      TimerTileModel(
          snapshot = WidgetStore.readSnapshot(context),
          state = WidgetStore.readTimerState(context),
          pendingStops = WidgetStore.pendingStoppedSessions(context),
          queued = WidgetStore.queuedIds(context),
          now = now,
          localMidnight = HomeWidgets.localMidnight(),
          locked = locked,
          text = TimerNotifications.text(context),
          words =
              TimerTileModel.Words(
                  signIn = context.getString(R.string.tile_sign_in),
                  openApp = context.getString(R.string.tile_open_app),
                  updateApp = context.getString(R.string.tile_update_app),
              ),
      )
}
