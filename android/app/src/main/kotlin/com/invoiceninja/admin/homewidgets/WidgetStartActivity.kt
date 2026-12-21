package com.invoiceninja.admin.homewidgets

import android.app.Activity
import android.content.pm.ShortcutManager
import android.os.Bundle
import com.invoiceninja.admin.Handoff
import java.util.UUID

/**
 * An idle Timer widget's recent task, tapped: queues a Start for the app and
 * opens it (docs/home-screen-widgets.md § The only write is a queued command).
 *
 * An activity, not [WidgetCommandReceiver]'s receiver: the app has to come to
 * the front, and Android 10+ won't let a receiver running in the background
 * start an activity. One started by the widget's own click is in the
 * foreground, so it can. It never starts the Flutter engine itself — it
 * writes the command, then brings MainActivity forward with the same
 * launcher-shaped intent as [com.invoiceninja.admin.DeepLinkReceiverActivity],
 * no extras, and the app applies the command when it opens.
 *
 * **Not exported**, so only this app's own PendingIntents reach it, as the
 * Stop receiver. `Theme.NoDisplay`: nothing is drawn, and it finishes in
 * `onCreate`, which that theme requires.
 */
class WidgetStartActivity : Activity() {
  override fun onCreate(savedInstanceState: Bundle?) {
    super.onCreate(savedInstanceState)
    // A recreation, or a relaunch from Recents, re-delivers the tap: queue
    // nothing for it (a second Start would only be skipped, but be honest).
    val replay =
        savedInstanceState != null ||
            intent.flags and android.content.Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0
    if (!replay) {
      queue()
      reportUsed()
    }
    startActivity(Handoff.launchIntent(this, null))
    finish()
  }

  /** A pin's launcher shortcut, used: the launcher ranks what is used. */
  private fun reportUsed() {
    val pinId = intent.getStringExtra(EXTRA_PIN).orEmpty()
    val companyId = intent.getStringExtra(EXTRA_COMPANY).orEmpty()
    if (pinId.isEmpty() || companyId.isEmpty()) return
    runCatching {
      getSystemService(ShortcutManager::class.java)?.reportShortcutUsed(PinShortcuts.id(companyId, pinId))
    }
  }

  private fun queue() {
    try {
      val taskId = intent.getStringExtra(EXTRA_TASK).orEmpty()
      val companyId = intent.getStringExtra(EXTRA_COMPANY).orEmpty()
      val drawnFor = intent.getStringExtra(EXTRA_USER).orEmpty()
      if (taskId.isEmpty() || taskId.startsWith("tmp_") || companyId.isEmpty()) return
      val pinId = intent.getStringExtra(EXTRA_PIN).orEmpty()
      if (pinId.isNotEmpty()) {
        queuePin(taskId, companyId, drawnFor, pinId)
        return
      }
      // The user is the snapshot's now, not the one the row was drawn for —
      // and when those differ (signed out, or someone else signed in since
      // the widget last redrew) nothing is queued: the app just opens.
      val snapshot = WidgetStore.readSnapshot(this) ?: return
      if (!snapshot.signedIn || snapshot.userId.isEmpty() || snapshot.userId != drawnFor) return
      if (snapshot.companies.none { it.id == companyId }) return
      val now = System.currentTimeMillis()
      // Small enough to write here, before the app is brought forward: the
      // command must be on disk before a cold start reads the folder.
      WidgetStore.queueCommand(
          this,
          WidgetStore.startCommand(
              id = UUID.randomUUID().toString(),
              userId = snapshot.userId,
              companyId = companyId,
              taskId = taskId,
              at = now,
          ),
      )
      HomeWidgetsChannel.active?.notifyCommandsQueued()
    } catch (e: Throwable) {
      // A full disk, say: the Start is lost but the app still opens, so the
      // user sees nothing started — never a crash on a widget tap.
      android.util.Log.w("HomeWidgets", "Widget Start not queued", e)
    }
  }

  /**
   * A pinned timer's launcher shortcut ([PinShortcuts]): a start of the pin,
   * or, from a running pin's "Stop", a stop of the session it showed. The app
   * opens either way (the toast with Undo is there).
   *
   * Signed out or under App Lock the shortcut reads "Pinned timer" and the
   * pin can't be checked here: the start is queued for the user it was drawn
   * for, and the app applies it after sign-in (that user, a company of
   * theirs, within `kWidgetStartMaxAge`) or unlock, starting nothing for a
   * pin since removed. Signed in and unlocked, only a pin the snapshot still
   * lists for this task: one removed, or someone else signed in, just opens
   * the app. Always a Start the app opens on, never a quick start: the app
   * comes forward anyway, and there it can ask about a booking.
   */
  private fun queuePin(taskId: String, companyId: String, drawnFor: String, pinId: String) {
    val snapshot = WidgetStore.readSnapshot(this) ?: return
    val now = System.currentTimeMillis()
    fun start(userId: String) {
      WidgetStore.queueCommand(
          this,
          WidgetStore.startCommand(
              id = UUID.randomUUID().toString(),
              userId = userId,
              companyId = companyId,
              taskId = taskId,
              at = now,
              pin = pinId,
              source = SOURCE_SHORTCUT,
          ),
      )
      HomeWidgetsChannel.active?.notifyCommandsQueued()
    }
    if (!snapshot.signedIn) {
      if (drawnFor.isNotEmpty()) start(drawnFor)
      return
    }
    if (snapshot.userId.isEmpty() || snapshot.userId != drawnFor) return
    if (snapshot.appLock || snapshot.tooNew) {
      start(snapshot.userId)
      return
    }
    if (snapshot.companies.none { it.id == companyId }) return
    val pin =
        snapshot.timer?.pins?.firstOrNull { it.pin == pinId && it.taskId == taskId && it.companyId == companyId }
            ?: return
    val stopSince = intent.getLongExtra(EXTRA_STOP_SINCE, 0)
    if (stopSince > 0) {
      // Only the session the shortcut showed: one since stopped, or another
      // since started, just opens the app.
      if (pin.runningSince != stopSince) return
      // Open in its form, or not the user's to stop: the app opens on it.
      if (!PinShortcuts.stoppable(snapshot, pin)) return
      WidgetStore.queueCommand(
          this,
          WidgetStore.stopCommand(UUID.randomUUID().toString(), snapshot.userId, companyId, taskId, stopSince, now),
      )
      val app = applicationContext
      // The widget and the timer notification show it stopped at once, as
      // after the widget's own Stop.
      HomeWidgets.worker.execute {
        runCatching {
          HomeWidgets.update(app, setOf(HomeWidgets.KIND_TIMER))
          TimerNotifications.update(app)
        }
      }
      HomeWidgetsChannel.active?.notifyCommandsQueued()
      return
    }
    // Running already (its shortcut not yet redrawn as Stop): just opens.
    if (pin.running) return
    start(snapshot.userId)
  }

  companion object {
    const val EXTRA_TASK = "taskId"
    const val EXTRA_COMPANY = "companyId"
    const val EXTRA_USER = "userId"
    const val EXTRA_PIN = "pin"

    /** A running pin's shortcut: the session start its Stop names. */
    const val EXTRA_STOP_SINCE = "stopSince"

    /** The queued command's `source` (`kWidgetCommandSourceShortcut`). */
    const val SOURCE_SHORTCUT = "shortcut"
  }
}
