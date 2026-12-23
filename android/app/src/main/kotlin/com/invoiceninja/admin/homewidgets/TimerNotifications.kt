package com.invoiceninja.admin.homewidgets

import android.Manifest
import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.drawable.Icon
import android.icu.text.MeasureFormat
import android.icu.util.Measure
import android.icu.util.MeasureUnit
import android.os.Build
import android.os.Bundle
import android.text.format.DateFormat
import android.text.format.DateUtils
import android.util.Log
import com.invoiceninja.admin.R
import java.time.Duration
import java.time.Instant
import java.util.Date
import java.util.Locale

/**
 * The running timer in Android's status bar, shade and Lock Screen
 * (docs/timer-everywhere.md): a Live Update — a promoted ongoing notification —
 * where the system allows one, else a plain ongoing notification; and the
 * stopped card for a Stop tapped here.
 *
 * Rendered only from the files: the snapshot the app writes (`write` with
 * `timer: true` re-renders), the commands queued, and the notification's own
 * state. Call [update] on [HomeWidgets.worker].
 *
 * - **Android 17**: `MetricStyle`, three clocks that tick by themselves — this
 *   session, the task against its estimate, today. Built by reflection, since
 *   the app compiles against Android 16; anything missing falls back to 16's.
 * - **Android 16**: `ProgressStyle`, the task's worked time against its
 *   estimate, the ninja as the tracker; the words re-posted every ten minutes.
 * - **Older**: the same as a plain ongoing notification with a bar.
 *
 * The status-bar chip and the header tick this session (`setWhen` +
 * `setUsesChronometer`). The brand's blue is fixed, never the user's accent;
 * a promoted notification may not be colourised, so it tints only the icon.
 * `VISIBILITY_PRIVATE` with a public version that names nothing: the system's
 * own sensitive-content setting decides what a locked phone shows (D2).
 */
object TimerNotifications {
  const val CHANNEL_ID = "running_timer_v2"

  /**
   * The channel up to 5.1.48, of low importance: Android calls that "silent",
   * and with its default Lock Screen settings leaves silent notifications off
   * the Lock Screen, or shows them only as an icon. An app can't raise a
   * channel it has made, so a new one replaced it ([ensureChannel]).
   */
  private const val OLD_CHANNEL_ID = "running_timer"
  const val RUNNING_ID = 7301
  const val STOPPED_ID = 7302

  private const val TAG = "TimerNotifications"
  private const val BLUE = 0xFF2F7DC3.toInt()
  private const val AMBER = 0xFFD9822B.toInt()
  private const val GREEN = 0xFF2E9E5B.toInt()

  /** `Notification.EXTRA_REQUEST_PROMOTED_ONGOING` (public from Android 16 QPR). */
  private const val EXTRA_REQUEST_PROMOTED = "android.requestPromotedOngoing"

  /** Android 17's `MetricStyle`. */
  private const val API_METRIC_STYLE = TimerNotificationStyle.API_METRIC

  /**
   * Makes the channel, once: of normal importance, so the timer is on the
   * Lock Screen without the user changing anything, but with no sound and no
   * vibration, so posting it is as quiet as before. Below high importance it
   * never peeks over what the user is doing.
   *
   * What the user had set on the channel it replaces is carried over: one they
   * turned off or down stays so.
   */
  fun ensureChannel(context: Context) {
    val manager = context.getSystemService(NotificationManager::class.java) ?: return
    val old = manager.getNotificationChannel(OLD_CHANNEL_ID)
    if (manager.getNotificationChannel(CHANNEL_ID) != null) {
      if (old != null) deleteOldChannel(manager)
      return
    }
    val channel =
        NotificationChannel(
            CHANNEL_ID,
            context.getString(R.string.widget_timer_name),
            channelImportance(
                old?.importance,
                userSet = old != null && Build.VERSION.SDK_INT >= 29 && old.hasUserSetImportance(),
            ),
        )
    channel.setSound(null, null)
    channel.enableVibration(false)
    if (old != null && Build.VERSION.SDK_INT >= 30 && old.hasUserSetSound()) {
      channel.setSound(old.sound, old.audioAttributes)
    }
    channel.setShowBadge(false)
    channel.lockscreenVisibility = old?.lockscreenVisibility ?: Notification.VISIBILITY_PRIVATE
    manager.createNotificationChannel(channel)
    if (old != null) deleteOldChannel(manager)
  }

  /** Refused while a foreground service still shows on it; the next post tries again. */
  private fun deleteOldChannel(manager: NotificationManager) {
    runCatching { manager.deleteNotificationChannel(OLD_CHANNEL_ID) }
        .onFailure { Log.w(TAG, "The old timer channel stays for now", it) }
  }

  /**
   * The new channel's importance, from the [old] one's. Low is what the app
   * itself had asked for, so it counts as a choice only where Android says the
   * user made it (Android 10 and up); anything else is not ours, so it is
   * theirs.
   */
  internal fun channelImportance(old: Int?, userSet: Boolean): Int =
      when {
        old == null -> NotificationManager.IMPORTANCE_DEFAULT
        userSet || old != NotificationManager.IMPORTANCE_LOW -> old
        else -> NotificationManager.IMPORTANCE_DEFAULT
      }

  /** Whether the app may post notifications at all (Android 13+ asks). */
  fun permitted(context: Context): Boolean {
    if (Build.VERSION.SDK_INT >= 33 &&
        context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
      return false
    }
    return context.getSystemService(NotificationManager::class.java)?.areNotificationsEnabled() ?: false
  }

  /** Whether Android shows ours as a Live Update; null where it has none (before 16). */
  fun promoted(context: Context): Boolean? {
    if (Build.VERSION.SDK_INT < 36) return null
    return runCatching { context.getSystemService(NotificationManager::class.java)?.canPostPromotedNotifications() }
        .getOrNull()
  }

  /** The model for now, from the files. */
  fun model(context: Context, now: Long = System.currentTimeMillis()): TimerNotificationModel =
      TimerNotificationModel(
          snapshot = WidgetStore.readSnapshot(context),
          state = WidgetStore.readTimerState(context),
          pendingStops = WidgetStore.pendingStoppedSessions(context),
          now = now,
          localMidnight = HomeWidgets.localMidnight(),
          today = isoToday(),
          text = text(context),
          queued = WidgetStore.queuedIds(context),
      )

  /** Re-renders both notifications from the files. On [HomeWidgets.worker]. */
  fun update(context: Context) {
    try {
      render(context)
    } catch (e: Throwable) {
      // Never the app: an exception escaping the worker kills the process.
      Log.w(TAG, "Timer notification not updated", e)
    }
  }

  private fun render(context: Context) {
    val manager = context.getSystemService(NotificationManager::class.java) ?: return
    val now = System.currentTimeMillis()
    val snapshot = WidgetStore.readSnapshot(context)
    if (snapshot == null || !snapshot.signedIn) {
      // Every session end: the notification goes, and so does what it
      // remembered of the user who left. Their queued commands stay
      // (docs/home-screen-widgets.md § Every session end).
      manager.cancel(RUNNING_ID)
      if (!TimerDrainService.running) manager.cancel(STOPPED_ID)
      if (snapshot != null) WidgetStore.clearTimerState(context)
      scheduleTick(context, null)
      return
    }
    var state = WidgetStore.readTimerState(context)
    val pruned = state.pruned(now, snapshot.writtenAt)
    val model = model(context, now)
    val running = model.running()
    // A swipe hides it only until the running set changes.
    val kept = if (state.dismissed != null && running?.signature != state.dismissed) pruned.copy(dismissed = null) else pruned
    if (kept != state) {
      state = kept
      WidgetStore.writeTimerState(context, state)
    }
    ensureChannel(context)
    if (running == null || running.hidden) {
      manager.cancel(RUNNING_ID)
    } else {
      postRunning(context, manager, running)
    }
    val stopped = model.stopped()
    if (stopped == null) {
      if (!TimerDrainService.running) manager.cancel(STOPPED_ID)
    } else {
      notify(manager, STOPPED_ID, buildStopped(context, stopped, now))
    }
    scheduleTick(context, running?.nextChange)
  }

  private fun notify(manager: NotificationManager, id: Int, notification: Notification) {
    try {
      manager.notify(id, notification)
    } catch (e: SecurityException) {
      // Notifications refused (Android 13+): Device Settings says so.
      Log.i(TAG, "Timer notification not allowed", e)
    }
  }

  /**
   * Posts the running notification in the richest style Android accepts: a
   * style refused while building or posting (MetricStyle is reflection
   * against a reference the app doesn't compile with) is retried one tier
   * down, so the timer is never left without its notification.
   */
  private fun postRunning(context: Context, manager: NotificationManager, r: TimerNotificationModel.Running) {
    try {
      val posted =
          TimerNotificationStyle.firstAccepted(
              TimerNotificationStyle.tiersFor(Build.VERSION.SDK_INT),
              rejected = { tier, e -> Log.w(TAG, "Timer notification refused in its $tier style", e) },
          ) { tier ->
            manager.notify(RUNNING_ID, buildRunning(context, r, tier))
          }
      if (posted == null) Log.w(TAG, "Timer notification refused in every style")
    } catch (e: SecurityException) {
      // Notifications refused (Android 13+): Device Settings says so.
      Log.i(TAG, "Timer notification not allowed", e)
    }
  }

  /** The stopped card as the short service shows it, or a bare "Syncing…" when there is none. */
  fun forService(context: Context): Notification {
    ensureChannel(context)
    val now = System.currentTimeMillis()
    val stopped = model(context, now).stopped()
    if (stopped != null) return buildStopped(context, stopped, now)
    val snapshot = WidgetStore.readSnapshot(context)
    return Notification.Builder(context, CHANNEL_ID)
        .setSmallIcon(R.drawable.ic_stat_ninja)
        .setColor(BLUE)
        .setContentTitle(snapshot?.string("syncing", "Syncing…") ?: "Syncing…")
        .setOngoing(true)
        .setOnlyAlertOnce(true)
        .build()
  }

  private fun buildRunning(
      context: Context,
      r: TimerNotificationModel.Running,
      tier: TimerNotificationStyle,
  ): Notification {
    val color = if (r.stillOnIt) AMBER else BLUE
    val open =
        HomeWidgets.link(
            context,
            r.openTask?.let { HomeWidgets.taskRoute(it.taskId) } ?: "/tasks",
            r.openTask?.companyId ?: r.companyId,
            REQUEST_OPEN,
        )
    val public =
        Notification.Builder(context, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_stat_ninja)
            .setColor(color)
            .setContentTitle(r.publicTitle)
            .setContentText(r.publicText)
            .setShowWhen(true)
            .setWhen(r.sessionStart)
            .setUsesChronometer(true)
            .setOngoing(true)
            .build()
    val b =
        Notification.Builder(context, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_stat_ninja)
            .setColor(color)
            .setContentTitle(r.title)
            .setContentText(contentText(r, tier))
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setShowWhen(true)
            .setWhen(r.sessionStart)
            .setUsesChronometer(true)
            .setVisibility(Notification.VISIBILITY_PRIVATE)
            .setPublicVersion(public)
            .setContentIntent(open)
            .setDeleteIntent(TimerActionReceiver.dismissed(context, r.signature))
            .setCategory(if (Build.VERSION.SDK_INT >= 31) Notification.CATEGORY_STOPWATCH else Notification.CATEGORY_PROGRESS)
    // MetricStyle's metrics take the text's place, so the client and project
    // go in the header there; everywhere else the header cut them.
    if (tier == TimerNotificationStyle.METRIC) r.who?.let { b.setSubText(it) }
    for ((i, action) in r.actions.withIndex()) {
      b.addAction(buildAction(context, action, i))
    }
    val style = style(context, r, tier)
    if (style != null) {
      b.setStyle(style)
    } else if (tier == TimerNotificationStyle.PLAIN && r.estimateSeconds != null && r.workedSeconds != null) {
      val max = minutes(r.estimateSeconds)
      b.setProgress(max, minOf(max, minutes(r.workedSeconds)), false)
    }
    if (Build.VERSION.SDK_INT >= 36) {
      b.addExtras(Bundle().apply { putBoolean(EXTRA_REQUEST_PROMOTED, true) })
    }
    return b.build()
  }

  /**
   * The client and project on a line of their own, the totals under it.
   * Collapsed, the notification shows the first line: whose work it is, beside
   * the ticking clock.
   */
  private fun contentText(r: TimerNotificationModel.Running, tier: TimerNotificationStyle): String =
      if (r.who == null || r.stillOnIt || tier == TimerNotificationStyle.METRIC) r.text else "${r.who}\n${r.text}"

  private fun style(
      context: Context,
      r: TimerNotificationModel.Running,
      tier: TimerNotificationStyle,
  ): Notification.Style? {
    if (r.lines.isNotEmpty()) return Notification.BigTextStyle().bigText(r.lines.joinToString("\n"))
    if (r.stillOnIt) return Notification.BigTextStyle().bigText(r.text)
    if (tier == TimerNotificationStyle.METRIC && Build.VERSION.SDK_INT >= API_METRIC_STYLE) {
      metricStyle(r)?.let { return it }
    }
    if (tier != TimerNotificationStyle.PLAIN &&
        Build.VERSION.SDK_INT >= 36 &&
        r.estimateSeconds != null &&
        r.workedSeconds != null) {
      val max = minutes(r.estimateSeconds)
      return Notification.ProgressStyle()
          .setStyledByProgress(true)
          .setProgressSegments(listOf(Notification.ProgressStyle.Segment(max).setColor(BLUE)))
          .setProgress(minOf(max, minutes(r.workedSeconds)))
          .setProgressTrackerIcon(Icon.createWithResource(context, R.drawable.ic_stat_ninja))
    }
    // Both lines when expanded: plain content text shows only its first.
    if (r.who != null && r.estimateSeconds == null) return Notification.BigTextStyle().bigText(contentText(r, tier))
    return null
  }

  /**
   * Android 17's `MetricStyle`: This session (the chronometer, the critical
   * metric that feeds the chip), Task, and Today in the adaptive format
   * ("2h 31m"), each ticking by itself. By reflection, against the API 37
   * reference (`Metric(MetricValue, CharSequence)`,
   * `TimeDifference.forStopwatch(Instant, int)`, `forPausedStopwatch(Duration,
   * int)`); null when any of it is missing, and the caller uses 16's style.
   */
  private fun metricStyle(r: TimerNotificationModel.Running): Notification.Style? =
      runCatching {
            val difference = Class.forName("android.app.Notification\$Metric\$TimeDifference")
            val value = Class.forName("android.app.Notification\$Metric\$MetricValue")
            val metric = Class.forName("android.app.Notification\$Metric")
            val styleClass = Class.forName("android.app.Notification\$MetricStyle")
            val int = Int::class.javaPrimitiveType
            val stopwatch = difference.getMethod("forStopwatch", Instant::class.java, int)
            val paused = difference.getMethod("forPausedStopwatch", Duration::class.java, int)
            val chronometer = difference.getField("FORMAT_CHRONOMETER").getInt(null)
            val adaptive = difference.getField("FORMAT_ADAPTIVE").getInt(null)
            val make = metric.getConstructor(value, CharSequence::class.java)
            val style = styleClass.getConstructor().newInstance()
            val add = styleClass.getMethod("addMetric", metric)
            add.invoke(style, make.newInstance(stopwatch.invoke(null, Instant.ofEpochMilli(r.sessionStart), chronometer), r.sessionLabel))
            r.taskStart?.let {
              add.invoke(style, make.newInstance(stopwatch.invoke(null, Instant.ofEpochMilli(it), adaptive), r.taskLabel))
            }
            val today =
                r.todayStart?.let { stopwatch.invoke(null, Instant.ofEpochMilli(it), adaptive) }
                    ?: r.todaySeconds?.let { paused.invoke(null, Duration.ofSeconds(it), adaptive) }
            today?.let { add.invoke(style, make.newInstance(it, r.todayLabel)) }
            style as Notification.Style
          }
          .onFailure { Log.w(TAG, "MetricStyle unavailable; using ProgressStyle", it) }
          .getOrNull()

  private fun buildStopped(context: Context, s: TimerNotificationModel.Stopped, now: Long): Notification {
    val open =
        s.openTask?.let { HomeWidgets.link(context, HomeWidgets.taskRoute(it.taskId), it.companyId, REQUEST_OPEN_STOPPED) }
            ?: HomeWidgets.openApp(context, REQUEST_OPEN_STOPPED)
    val public =
        Notification.Builder(context, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_stat_ninja)
            .setColor(GREEN)
            .setContentTitle(s.title)
            .build()
    val b =
        Notification.Builder(context, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_stat_ninja)
            .setColor(GREEN)
            .setContentTitle(s.title)
            .setContentText(s.text)
            .setOngoing(s.syncing)
            .setOnlyAlertOnce(true)
            .setShowWhen(true)
            .setWhen(s.stops.first().stoppedAt)
            .setVisibility(Notification.VISIBILITY_PRIVATE)
            .setPublicVersion(public)
            .setContentIntent(open)
            .setCategory(Notification.CATEGORY_STATUS)
    if (!s.syncing && s.until > now) b.setTimeoutAfter(s.until - now)
    s.undo?.let { b.addAction(buildAction(context, it, 0)) }
    return b.build()
  }

  private fun buildAction(context: Context, action: TimerNotificationModel.Action, index: Int): Notification.Action {
    val stop = Icon.createWithResource(context, R.drawable.widget_stop_glyph)
    val none = Icon.createWithResource(context, R.drawable.ic_stat_ninja)
    return when (action) {
      is TimerNotificationModel.Action.Stop ->
          Notification.Action.Builder(stop, action.label, TimerActionReceiver.stop(context, listOf(action.timer), index))
              .build()
      is TimerNotificationModel.Action.StopAll ->
          Notification.Action.Builder(stop, action.label, TimerActionReceiver.stop(context, action.timers, index)).build()
      is TimerNotificationModel.Action.KeepGoing ->
          Notification.Action.Builder(none, action.label, TimerActionReceiver.keepGoing(context, action.timer)).build()
      is TimerNotificationModel.Action.OpenTask ->
          Notification.Action.Builder(
                  none,
                  action.label,
                  HomeWidgets.link(context, HomeWidgets.taskRoute(action.timer.taskId), action.timer.companyId, REQUEST_OPEN_TASK),
              )
              .build()
      is TimerNotificationModel.Action.Switch ->
          Notification.Action.Builder(none, action.label, HomeWidgets.link(context, "/tasks", action.companyId, REQUEST_SWITCH))
              .build()
      is TimerNotificationModel.Action.Undo ->
          Notification.Action.Builder(none, action.label, TimerActionReceiver.undo(context, action.stops.map { it.id }))
              .build()
    }
  }

  /**
   * Re-renders at [at]: "Still on it?", the ten-minute re-post of Task and
   * Today as text, midnight. Inexact, and needs no exact-alarm permission.
   */
  private fun scheduleTick(context: Context, at: Long?) {
    val alarm = context.getSystemService(AlarmManager::class.java) ?: return
    val tick = TimerActionReceiver.tick(context)
    if (at == null) alarm.cancel(tick) else alarm.set(AlarmManager.RTC, at, tick)
  }

  private fun minutes(seconds: Long): Int = (seconds / 60).coerceIn(1, Int.MAX_VALUE.toLong()).toInt()

  private fun isoToday(): String {
    val c = java.util.Calendar.getInstance()
    return String.format(
        Locale.ROOT,
        "%04d-%02d-%02d",
        c.get(java.util.Calendar.YEAR),
        c.get(java.util.Calendar.MONTH) + 1,
        c.get(java.util.Calendar.DAY_OF_MONTH),
    )
  }

  internal fun text(context: Context): TimerNotificationModel.TimerText {
    val time = DateFormat.getTimeFormat(context)
    val locale = Locale.getDefault()
    val narrow = MeasureFormat.getInstance(locale, MeasureFormat.FormatWidth.NARROW)
    return object : TimerNotificationModel.TimerText {
      override fun time(ms: Long): String = time.format(Date(ms))

      override fun dateTime(ms: Long): String =
          DateUtils.formatDateTime(
              context,
              ms,
              DateUtils.FORMAT_SHOW_DATE or DateUtils.FORMAT_ABBREV_MONTH or DateUtils.FORMAT_NO_YEAR or DateUtils.FORMAT_SHOW_TIME,
          )

      override fun duration(seconds: Long): String {
        val minutes = maxOf(0L, seconds) / 60
        val h = minutes / 60
        val m = minutes % 60
        val parts =
            when {
              h == 0L -> arrayOf(Measure(m, MeasureUnit.MINUTE))
              m == 0L -> arrayOf(Measure(h, MeasureUnit.HOUR))
              else -> arrayOf(Measure(h, MeasureUnit.HOUR), Measure(m, MeasureUnit.MINUTE))
            }
        return narrow.formatMeasures(*parts)
      }

      override fun clock(seconds: Long): String = HomeWidgets.elapsedText(seconds, locale)
    }
  }

  /** The running set as Device Settings reads it (`timerNotificationState`). */
  fun hidden(context: Context): Boolean = model(context).running()?.hidden ?: false

  private const val REQUEST_OPEN = 7301_0
  private const val REQUEST_OPEN_STOPPED = 7301_1
  private const val REQUEST_OPEN_TASK = 7301_2
  private const val REQUEST_SWITCH = 7301_3
}
