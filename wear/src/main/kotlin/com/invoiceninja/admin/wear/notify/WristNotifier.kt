package com.invoiceninja.admin.wear.notify

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.SystemClock
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.wear.ongoing.OngoingActivity
import androidx.wear.ongoing.Status
import com.invoiceninja.admin.wear.MainActivity
import com.invoiceninja.admin.wear.R
import com.invoiceninja.admin.wear.Wrist
import com.invoiceninja.admin.wear.contract.Durations
import com.invoiceninja.admin.wear.model.TimerView
import com.invoiceninja.admin.wear.model.WristState
import com.invoiceninja.admin.wear.ui.Haptics
import com.invoiceninja.admin.wear.ui.Texts

/**
 * The watch's own notifications (D9, D11: one owner per notification): the
 * running timer as an Ongoing Activity (the ninja on the face's indicator
 * and in recents, a tap to the running screen), Still on it? at
 * `stillOnItAt`, and a refused command's "Not recorded". They are public
 * surfaces, so they name a task only with `faceNames`.
 */
object WristNotifier {
  const val CHANNEL_RUNNING = "running_timer"
  const val CHANNEL_STILL_ON_IT = "still_on_it"
  const val CHANNEL_NOT_RECORDED = "not_recorded"
  private const val ID_RUNNING = 7401
  private const val ID_STILL_ON_IT = 7402
  private const val ID_NOTICE_BASE = 7500

  fun update(wrist: Wrist, state: WristState, now: Long) {
    val context = wrist.context
    channels(context)
    val manager = NotificationManagerCompat.from(context)
    val ready = state as? WristState.Ready
    if (ready == null || ready.running.isEmpty()) {
      manager.cancel(ID_RUNNING)
      manager.cancel(ID_STILL_ON_IT)
    } else {
      running(context, ready, now)
      stillOnIt(wrist, ready, now)
    }
    // Posted only where it can be seen; otherwise the app shows the notice
    // (RootScreen) and marks it seen there.
    if (ready != null && ready.notices.isNotEmpty() && canPost(manager, CHANNEL_NOT_RECORDED)) {
      val texts = Texts(context, ready.words)
      for (notice in ready.notices) {
        val intent =
            WristReceiver.intent(context, WristReceiver.ACTION_OPEN_ON_PHONE)
                .putExtra(WristReceiver.EXTRA_COMPANY, notice.companyId)
                .putExtra(WristReceiver.EXTRA_TASK, notice.taskId)
        val builder =
            NotificationCompat.Builder(context, CHANNEL_NOT_RECORDED)
                .setSmallIcon(R.drawable.ic_stat_ninja)
                .setContentTitle(context.getString(R.string.not_recorded_title))
                .setContentText(texts.notice(notice, ready.faceNames))
                .setStyle(NotificationCompat.BigTextStyle().bigText(texts.notice(notice, ready.faceNames)))
                .setContentIntent(openApp(context))
                .setAutoCancel(true)
                .addAction(
                    0,
                    context.getString(R.string.open_on_phone),
                    PendingIntent.getBroadcast(
                        context,
                        notice.commandId.hashCode(),
                        intent,
                        PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
                    ),
                )
        notify(context, ID_NOTICE_BASE + (notice.commandId.hashCode() and 0xFF), builder)
      }
      Haptics.play(context, Haptics.Kind.REFUSED)
      wrist.markNotified(ready.notices.map { it.actionId }.toSet())
    }
  }

  /** Notifications allowed, and this channel not turned off. */
  fun canPost(manager: NotificationManagerCompat, channel: String): Boolean =
      manager.areNotificationsEnabled() &&
          manager.getNotificationChannelCompat(channel)?.importance != NotificationManagerCompat.IMPORTANCE_NONE

  private fun running(context: Context, state: WristState.Ready, now: Long) {
    val texts = Texts(context, state.words)
    val newest = state.running.first()
    val title =
        when {
          state.running.size > 1 -> state.words.fill("timer_running_count", "count" to "${state.running.size}")
          state.faceNames && newest.title.isNotEmpty() -> newest.title
          else -> state.words["timer_running"]
        }
    val open = openApp(context)
    val builder =
        NotificationCompat.Builder(context, CHANNEL_RUNNING)
            .setSmallIcon(R.drawable.ic_stat_ninja)
            .setContentTitle(title)
            .setContentText(texts.since(newest.runningSince, now))
            .setOngoing(true)
            .setSilent(true)
            .setCategory(NotificationCompat.CATEGORY_STOPWATCH)
            .setUsesChronometer(true)
            .setWhen(newest.runningSince)
            .setShowWhen(true)
            .setContentIntent(open)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
    val single = state.single
    if (single != null && single.canStop) {
      builder.addAction(0, state.words["stop"], stopIntent(context, single, ID_RUNNING))
    }
    val sinceElapsed = SystemClock.elapsedRealtime() - (now - newest.runningSince)
    val status =
        Status.Builder()
            .addTemplate("#time#")
            .addPart("time", Status.StopwatchPart(sinceElapsed))
            .build()
    try {
      OngoingActivity.Builder(context, ID_RUNNING, builder)
          .setStaticIcon(R.drawable.ic_stat_ninja)
          .setTouchIntent(open)
          .setStatus(status)
          .setCategory(NotificationCompat.CATEGORY_STOPWATCH)
          .build()
          .apply(context)
    } catch (e: Exception) {
      Log.w(TAG, "Ongoing Activity not set", e)
    }
    notify(context, ID_RUNNING, builder)
  }

  private fun stillOnIt(wrist: Wrist, state: WristState.Ready, now: Long) {
    val context = wrist.context
    val manager = NotificationManagerCompat.from(context)
    val timer = state.stillOnIt(now)
    if (timer == null) {
      manager.cancel(ID_STILL_ON_IT)
      return
    }
    val key = "${timer.companyId}/${timer.taskId}@${timer.stillOnItAt}"
    if (wrist.store.stillOnItPosted == key) return
    wrist.store.stillOnItPosted = key
    val texts = Texts(context, state.words)
    val name = if (state.faceNames && timer.title.isNotEmpty()) timer.title else state.words["timer_running"]
    val builder =
        NotificationCompat.Builder(context, CHANNEL_STILL_ON_IT)
            .setSmallIcon(R.drawable.ic_stat_ninja)
            .setContentTitle(state.words["timer_still_on_it"])
            .setContentText("$name · ${texts.since(timer.runningSince, now)}")
            .setContentIntent(openApp(context))
            .setAutoCancel(true)
            .addAction(
                0,
                context.getString(R.string.stop_now_bills, Durations.short(timer.sessionSeconds(now), false)),
                stopIntent(context, timer, ID_STILL_ON_IT),
            )
            .addAction(
                0,
                state.words["timer_keep_going"],
                PendingIntent.getBroadcast(
                    context,
                    ID_STILL_ON_IT + 1,
                    WristReceiver.intent(context, WristReceiver.ACTION_KEEP_GOING).timer(timer),
                    PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
                ),
            )
    notify(context, ID_STILL_ON_IT, builder)
  }

  private fun stopIntent(context: Context, timer: TimerView, code: Int): PendingIntent =
      PendingIntent.getBroadcast(
          context,
          code,
          WristReceiver.intent(context, WristReceiver.ACTION_STOP).timer(timer),
          PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
      )

  private fun Intent.timer(timer: TimerView): Intent =
      putExtra(WristReceiver.EXTRA_COMPANY, timer.companyId)
          .putExtra(WristReceiver.EXTRA_TASK, timer.taskId)
          .putExtra(WristReceiver.EXTRA_SINCE, timer.runningSince)

  fun openApp(context: Context): PendingIntent =
      PendingIntent.getActivity(
          context,
          0,
          Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
          PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
      )

  private fun notify(context: Context, id: Int, builder: NotificationCompat.Builder) {
    try {
      NotificationManagerCompat.from(context).notify(id, builder.build())
    } catch (e: SecurityException) {
      // Notifications not allowed on this watch: the app and tile still show it.
      Log.i(TAG, "Notification not allowed", e)
    }
  }

  private fun channels(context: Context) {
    val manager = context.getSystemService(NotificationManager::class.java) ?: return
    manager.createNotificationChannel(
        NotificationChannel(CHANNEL_RUNNING, context.getString(R.string.channel_running), NotificationManager.IMPORTANCE_LOW),
    )
    manager.createNotificationChannel(
        NotificationChannel(
            CHANNEL_STILL_ON_IT,
            context.getString(R.string.channel_still_on_it),
            NotificationManager.IMPORTANCE_DEFAULT,
        ),
    )
    manager.createNotificationChannel(
        NotificationChannel(
            CHANNEL_NOT_RECORDED,
            context.getString(R.string.channel_not_recorded),
            NotificationManager.IMPORTANCE_HIGH,
        ),
    )
  }

  private const val TAG = "WristNotifier"
}
