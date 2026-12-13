package com.invoiceninja.admin.homewidgets

import android.app.job.JobInfo
import android.app.job.JobScheduler
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Build
import android.util.Log
import org.json.JSONObject

/**
 * The phone's side of the Wear OS relay that needs no Play services
 * (docs/watch-apps.md): the projection Dart writes, the Wear app's commands
 * into the queued-command path the notification already uses, and their
 * drain. The Data Layer itself (`DataClient`, `MessageClient`,
 * `CapabilityClient`) lives only in the store build's
 * `packages/store_services` (`WearRelay.kt` there), which talks to this over
 * explicit broadcasts to this package: the F-Droid build has no Play services,
 * no listener and so no sender, and these broadcasts go nowhere.
 *
 * ```
 * Dart write(watch:) ─► WidgetStore.writeWatchState ─► ACTION_PUBLISH ─► WearRelay: DataClient /timer/state
 * Wear /timer/cmd ─► WearRelay ─► ACTION_COMMAND ─► WatchCommandReceiver ─► accept(): check, queue, drain
 * WatchDrainJob (expedited) ─► AppEngine drain ─► ACTION_REPLY ─► WearRelay: MessageClient /timer/reply
 * ```
 */
object WatchRelay {
  private const val TAG = "WatchRelay"

  /** App → store plugin: send the projection in [EXTRA_PAYLOAD] as `/timer/state`. */
  const val ACTION_PUBLISH = "com.invoiceninja.admin.watch.PUBLISH"

  /** App → store plugin: send the verdict or drain reply in [EXTRA_PAYLOAD] to [EXTRA_NODE] (all nodes when absent). */
  const val ACTION_REPLY = "com.invoiceninja.admin.watch.REPLY"

  /** Store plugin → app: a command from the watch, in [EXTRA_PAYLOAD], from [EXTRA_NODE]. */
  const val ACTION_COMMAND = "com.invoiceninja.admin.watch.COMMAND"

  /** Store plugin → app: the watch app opened and asks for a fresh look (D3). */
  const val ACTION_LOOK = "com.invoiceninja.admin.watch.LOOK"

  /** Store plugin → app: whether a watch app is installed, in [EXTRA_INSTALLED]. */
  const val ACTION_CHANGED = "com.invoiceninja.admin.watch.CHANGED"

  const val EXTRA_PAYLOAD = "payload"
  const val EXTRA_NODE = "node"
  const val EXTRA_INSTALLED = "installed"

  private const val DRAIN_JOB_ID = 0x1A7C4

  /** Whether a command schedules the drain job, or the running one drains again. */
  val drainGate = WatchDrainGate()

  /**
   * The verdict on [bytes] and the ids to remember after it — the whole
   * decision, with no files and no Android, for `WatchRelayTest`.
   */
  fun decide(
      bytes: ByteArray,
      stateText: String?,
      seen: List<String>,
      nowMs: Long,
  ): Pair<WatchRelayCheck.Verdict, List<String>> {
    val state = stateText?.let { runCatching { JSONObject(it) }.getOrNull() }
    val verdict = WatchRelayCheck.check(bytes, state, nowMs, seen.toSet())
    val id = verdict.id
    return verdict to if (verdict.queued && id != null) WatchRelayCheck.remember(id, seen) else seen
  }

  /**
   * A message from the watch: checked, queued as `commands/<id>.json`, the
   * notification redrawn, the live app pinged and the drain scheduled; the
   * verdict goes back to [node] at once. Worker thread.
   */
  fun accept(context: Context, payload: String?, node: String?) {
    val app = context.applicationContext
    val (verdict, seen) =
        decide(
            payload?.toByteArray(Charsets.UTF_8) ?: ByteArray(0),
            WidgetStore.readWatchState(app),
            WidgetStore.readWatchRelaySeen(app),
            System.currentTimeMillis(),
        )
    // One line per message, which the launch smoke reads (step 3b).
    Log.i(TAG, "Watch command ${verdict.reason}")
    var reply = verdict.reply()
    val command = verdict.command
    if (verdict.queued && command != null) {
      try {
        WidgetStore.queueCommand(app, command)
        WidgetStore.writeWatchRelaySeen(app, seen)
        TimerNotifications.update(app)
        HomeWidgetsChannel.active?.notifyCommandsQueued()
        scheduleDrain(app)
      } catch (e: Exception) {
        Log.w(TAG, "Watch command not queued", e)
        reply = WatchRelayCheck.Verdict("notWritten", verdict.id).reply()
      }
    }
    sendReply(app, reply.toString(), node)
  }

  /** Dart wrote a projection: keep it, and have the store plugin send it. */
  fun publish(context: Context, json: String) {
    if (json.toByteArray(Charsets.UTF_8).size > WatchRelayCheck.STATE_MAX_BYTES) return
    WidgetStore.writeWatchState(context, json)
    broadcast(context, Intent(ACTION_PUBLISH).putExtra(EXTRA_PAYLOAD, json))
  }

  /** The watch asked for a fresh look: the last projection now, a new one if the app runs. */
  fun look(context: Context) {
    WidgetStore.readWatchState(context)?.let {
      broadcast(context, Intent(ACTION_PUBLISH).putExtra(EXTRA_PAYLOAD, it))
    }
    HomeWidgetsChannel.active?.notifyWatchLook()
  }

  /** A watch app came or went: the app rebuilds with `timer.watch` changed. */
  fun changed(context: Context, installed: Boolean) {
    if (WidgetStore.watchInstalled(context) == installed) return
    WidgetStore.setWatchInstalled(context, installed)
    HomeWidgetsChannel.active?.notifyWidgetsChanged()
  }

  /**
   * What the watch is told after a drain: `{v, kind: "drain", ...reply}`, or
   * `{v, kind: "drain", unknown: true}` when Dart never answered. Pure.
   */
  fun drainReply(reply: Map<*, *>?): String {
    val out = JSONObject()
    out.put("v", WatchRelayCheck.VERSION)
    out.put("kind", "drain")
    if (reply == null) {
      out.put("unknown", true)
      return out.toString()
    }
    for ((k, v) in reply) {
      if (k is String) out.put(k, JSONObject.wrap(v))
    }
    return out.toString()
  }

  fun sendReply(context: Context, json: String, node: String?) {
    broadcast(
        context,
        Intent(ACTION_REPLY).putExtra(EXTRA_PAYLOAD, json).apply {
          if (node != null) putExtra(EXTRA_NODE, node)
        },
    )
  }

  /**
   * The store plugin's receiver, by name: the app module can't link the
   * plugin (the F-Droid build has none), and a broadcast to a class that isn't
   * in the APK goes nowhere.
   */
  const val PLUGIN_RECEIVER = "com.invoiceninja.store_services.WearRelayReceiver"

  /** This app's own receiver for what the plugin hands over ([WatchCommandReceiver]). */
  const val APP_RECEIVER = "com.invoiceninja.admin.homewidgets.WatchCommandReceiver"

  /** To the plugin's receiver by component: never a broadcast another app could read. */
  private fun broadcast(context: Context, intent: Intent) {
    context.sendBroadcast(intent.setClassName(context.packageName, PLUGIN_RECEIVER))
  }

  /**
   * The drain for a watch command (decision D2): an expedited job, since a
   * Data Layer listener may not start a foreground service. Below Android 12,
   * or out of expedited quota, an ordinary job due at once.
   */
  fun scheduleDrain(context: Context, afterRun: Boolean = false) {
    val scheduler = context.getSystemService(JobScheduler::class.java) ?: return
    // Never over a running job: scheduling its id again stops it, engine and
    // all, mid-drain. It drains once more instead (and the live engine, if
    // any, was pinged above).
    val pending = scheduler.getPendingJob(DRAIN_JOB_ID) != null
    // [afterRun]: the job that owes it has given its engine back, so
    // replacing it (the system may still count it running) stops nothing.
    if (!afterRun && drainGate.request(pending) != WatchDrainGate.Ask.SCHEDULE) return
    val component = ComponentName(context, WatchDrainJob::class.java)
    if (Build.VERSION.SDK_INT >= 31) {
      val expedited = JobInfo.Builder(DRAIN_JOB_ID, component).setExpedited(true).build()
      if (scheduler.schedule(expedited) == JobScheduler.RESULT_SUCCESS) return
    }
    val plain = JobInfo.Builder(DRAIN_JOB_ID, component).setOverrideDeadline(0).build()
    if (scheduler.schedule(plain) != JobScheduler.RESULT_SUCCESS) {
      // Not scheduled: the command waits for the app's next run.
      Log.w(TAG, "Watch drain not scheduled")
    }
  }
}
