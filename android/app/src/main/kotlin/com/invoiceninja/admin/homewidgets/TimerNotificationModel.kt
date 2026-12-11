package com.invoiceninja.admin.homewidgets

/**
 * What the timer notification says, worked out from the snapshot's `timer`
 * block and the notification's own state — plain data, so it is tested on the
 * JVM (`TimerNotificationModelTest`); `TimerNotifications` turns it into
 * Android notifications (docs/timer-everywhere.md).
 *
 * Two notifications: the running timer(s), ongoing and promoted where Android
 * allows (a Live Update), and the stopped card for the latest Stop tapped
 * here, which carries "Syncing" while the short service sends it and Undo for
 * 15 minutes.
 */
class TimerNotificationModel(
    private val snapshot: WidgetSnapshot?,
    private val state: TimerNotificationState,
    /** `WidgetStore.stopKey`s of every stop still queued (a widget's or ours). */
    private val pendingStops: Set<String>,
    private val now: Long,
    /** The start of the device's day, epoch ms. */
    private val localMidnight: Long,
    /** The device's day, `yyyy-MM-dd`. */
    private val today: String,
    private val text: TimerText,
) {
  /** The words and numbers the device formats: times, durations, clocks. */
  interface TimerText {
    /** "9:42 AM". */
    fun time(ms: Long): String

    /** "Dec 9, 9:42 AM", for a start before yesterday. */
    fun dateTime(ms: Long): String

    /** "2h 31m", "3h", "45m". */
    fun duration(seconds: Long): String

    /** "1:24:07". */
    fun clock(seconds: Long): String
  }

  sealed class Action {
    data class Stop(val timer: TimerBlock.Timer, val label: String) : Action()

    data class StopAll(val timers: List<TimerBlock.Timer>, val label: String) : Action()

    data class KeepGoing(val timer: TimerBlock.Timer, val label: String) : Action()

    data class OpenTask(val timer: TimerBlock.Timer, val label: String) : Action()

    data class Switch(val companyId: String, val label: String) : Action()

    data class Undo(val stops: List<TimerNotificationState.StopRecord>, val label: String) : Action()
  }

  data class Running(
      /** Newest first. */
      val timers: List<TimerBlock.Timer>,
      val count: Int,
      val title: String,
      val text: String,
      /** Several timers: a line each, for the expanded view. */
      val lines: List<String>,
      /** Client · project, when names may show. */
      val subText: String?,
      val publicTitle: String,
      val publicText: String,
      /** This session's start — the chronometer, the status-bar chip. */
      val sessionStart: Long,
      /** One timer: where the task's worked time counts up from. */
      val taskStart: Long?,
      val workedSeconds: Long?,
      val estimateSeconds: Long?,
      /** Today counts up from here (one timer, no stop of ours since). */
      val todayStart: Long?,
      /** Today as of now, when it can't tick; null when hidden (another day). */
      val todaySeconds: Long?,
      val sessionLabel: String,
      val taskLabel: String,
      val todayLabel: String,
      val stillOnIt: Boolean,
      val actions: List<Action>,
      /** What a tap on it opens: the task, or the task list for several. */
      val openTask: TimerBlock.Timer?,
      val companyId: String,
      /** The running set, for the swipe-away: hidden until it changes. */
      val signature: String,
      val hidden: Boolean,
      /** When the text changes on its own next: a re-render is due then. */
      val nextChange: Long?,
  )

  data class Stopped(
      val stops: List<TimerNotificationState.StopRecord>,
      val title: String,
      val text: String,
      val syncing: Boolean,
      val undo: Action.Undo?,
      /** When Undo goes, and the card with it. */
      val until: Long,
      val openTask: TimerBlock.Timer?,
  )

  private val block: TimerBlock? =
      snapshot?.takeIf { it.signedIn && !it.tooNew }?.timer?.takeIf { it.live }

  /** The snapshot's words, in the app's language; [fallback] before any snapshot. */
  private class Strings(private val snapshot: WidgetSnapshot?) {
    fun string(key: String, fallback: String): String = snapshot?.string(key, fallback) ?: fallback
  }

  private val s = Strings(snapshot)

  private val names: Boolean
    get() = block?.names ?: false

  /** Whether the snapshot was written after [at] — and so already knows of it. */
  private fun writtenAfter(at: Long): Boolean = (snapshot?.writtenAt ?: 0L) > at

  /** Sessions a Stop of ours still hides: until the app has written after it. */
  private val stoppedHere: Map<String, TimerNotificationState.StopRecord> =
      state.stops
          .filter { it.undoneAt == null && !writtenAfter(it.stoppedAt) }
          .associateBy { it.timer.sessionKey }

  /** Sessions an Undo Stop of ours runs again, until the app writes after it. */
  private val undoneHere: Set<String> =
      state.stops
          .filter { it.undoneAt != null && !writtenAfter(it.undoneAt) }
          .map { it.timer.sessionKey }
          .toSet()

  /** Stopped already — unless undone since, its `stop` and `undoStop` both still queued. */
  private fun hidden(t: TimerBlock.Timer): Boolean =
      t.sessionKey !in undoneHere &&
          (WidgetStore.stopKey(t.taskId, t.runningSince) in pendingStops || t.sessionKey in stoppedHere)

  fun running(): Running? {
    val block = block ?: return null
    val listed = block.timers.filterNot(::hidden)
    // An Undo Stop the app hasn't written a snapshot after: the timer runs
    // again, as it was shown, until the snapshot says otherwise.
    val restored =
        state.stops
            .filter { s ->
              s.undoneAt != null &&
                  !writtenAfter(s.undoneAt) &&
                  block.timers.none { it.sessionKey == s.timer.sessionKey }
            }
            .map { it.timer }
    val timers = (listed + restored).distinctBy { it.sessionKey }.sortedByDescending { it.runningSince }
    if (timers.isEmpty()) return null
    val hiddenCount = block.timers.size - listed.size
    val count = maxOf(timers.size, block.runningCount - hiddenCount + restored.size)
    val newest = timers.first()
    val single = if (timers.size == 1 && count == 1) newest else null

    // Today: this device's finished work plus each timer's share of the day,
    // and the share of each one stopped here (the app hasn't added it yet).
    // Hidden once the block is for another day.
    val todayShown = block.day == today
    fun share(since: Long, until: Long) = maxOf(0L, (until - maxOf(since, localMidnight)) / 1000)
    val todaySeconds =
        if (!todayShown) null
        else
            block.todayDone +
                timers.sumOf { share(it.runningSince, now) } +
                stoppedHere.values.sumOf { share(it.timer.runningSince, it.stoppedAt) }
    val todayStart =
        if (todayShown && single != null && restored.isEmpty() && stoppedHere.isEmpty())
            block.todayStart
        else null

    val taskLabel = s.string("task", "Task")
    val todayLabel = s.string("today", "Today")
    val stopLabel = s.string("stop", "Stop")
    val todayText = todaySeconds?.let { "$todayLabel ${text.duration(it)}" }

    // "Still on it?": its own threshold, or the last Keep going plus the
    // setting's — whichever is later.
    val stillOnItAt =
        single?.stillOnItAt?.let { at ->
          val kept = state.keepGoing[single.sessionKey]
          val after = block.stillOnItAfterSeconds
          if (kept != null && after != null) maxOf(at, kept + after * 1000) else at
        }
    val stillOnIt = stillOnItAt != null && now >= stillOnItAt

    val title: String
    val body: String
    val lines: List<String>
    var subText: String? = null
    var worked: Long? = null
    val actions = mutableListOf<Action>()
    if (single != null) {
      worked = single.workedSoFar + maxOf(0L, (now - single.runningSince) / 1000)
      val taskText =
          if (single.estimate != null)
              HomeWidgets.fill(
                  s.string("timer_task_of_estimate", "Task :worked of :estimate est."),
                  mapOf("worked" to text.duration(worked), "estimate" to text.duration(single.estimate)),
              )
          else "$taskLabel ${text.duration(worked)}"
      val named = names && single.title.isNotEmpty()
      title =
          when {
            stillOnIt -> s.string("timer_still_on_it", "Still on it?")
            named -> single.title
            else -> s.string("timer_running", "Timer running")
          }
      body =
          if (stillOnIt)
              listOf(since(single.runningSince), s.string("timer_stopped_earlier", "Stopped earlier? Pick the time"))
                  .joinToString(" · ")
          else if (named) listOfNotNull(taskText, todayText).joinToString(" · ")
          else listOfNotNull(since(single.runningSince), todayText).joinToString(" · ")
      lines = emptyList()
      if (named) subText = listOf(single.client, single.project).filter { it.isNotEmpty() }.joinToString(" · ").ifEmpty { null }
      when {
        single.inForm -> actions += Action.OpenTask(single, s.string("timer_open_task", "Open task"))
        stillOnIt -> {
          if (single.canStop) actions += Action.Stop(single, s.string("timer_stop_now", "Stop now"))
          actions += Action.KeepGoing(single, s.string("timer_keep_going", "Keep going"))
        }
        single.canStop -> actions += Action.Stop(single, stopLabel)
      }
      if (!stillOnIt) actions += Action.Switch(single.companyId, s.string("timer_switch", "Switch…"))
    } else {
      title = HomeWidgets.fill(s.string("timer_running_count", ":count timers running"), mapOf("count" to "$count"))
      lines =
          timers.map { t ->
            if (names && t.title.isNotEmpty()) "${t.title} · ${since(t.runningSince)}" else since(t.runningSince)
          } + listOfNotNull(todayText)
      body = lines.first()
      val stoppable = timers.filter { it.canStop && !it.inForm }
      // Three actions at most: a Stop each for two, plus Stop all; past two,
      // Stop all and Switch.
      if (timers.size == 2) {
        for (t in stoppable) {
          val name = if (names && t.title.isNotEmpty()) t.title else text.time(t.runningSince)
          actions += Action.Stop(t, "$stopLabel · $name")
        }
      }
      if (stoppable.size >= 2) actions += Action.StopAll(stoppable, s.string("stop_all", "Stop all"))
      if (timers.size > 2) actions += Action.Switch(newest.companyId, s.string("timer_switch", "Switch…"))
    }

    val signature =
        timers.map { it.sessionKey }.sorted().joinToString(",") + if (stillOnIt) "|still" else ""
    val nextChanges =
        listOfNotNull(
            stillOnItAt?.takeIf { it > now },
            // Task and Today as text move by the minute; re-posted every ten.
            now + RETEXT_EVERY_MS,
            localMidnight + DAY_MS,
        )
    return Running(
        timers = timers,
        count = count,
        title = title,
        text = body,
        lines = lines,
        subText = subText,
        publicTitle =
            if (single != null) s.string("timer_running", "Timer running")
            else HomeWidgets.fill(s.string("timer_running_count", ":count timers running"), mapOf("count" to "$count")),
        publicText = since(newest.runningSince),
        sessionStart = newest.runningSince,
        taskStart = single?.let { it.runningSince - it.workedSoFar * 1000 },
        workedSeconds = worked,
        estimateSeconds = single?.estimate,
        todayStart = todayStart,
        todaySeconds = todaySeconds,
        sessionLabel = s.string("timer_this_session", "This session"),
        taskLabel =
            single?.estimate?.let {
              HomeWidgets.fill(s.string("timer_task_estimate_label", "Task · :estimate est."), mapOf("estimate" to text.duration(it)))
            } ?: taskLabel,
        todayLabel = todayLabel,
        stillOnIt = stillOnIt,
        actions = actions,
        openTask = single,
        companyId = newest.companyId,
        signature = signature,
        hidden = state.dismissed == signature,
        nextChange = nextChanges.minOrNull(),
    )
  }

  fun stopped(): Stopped? {
    if (block == null) return null
    val latest = state.stops.filter { it.undoneAt == null }.maxByOrNull { it.stoppedAt } ?: return null
    val batch = state.stops.filter { it.undoneAt == null && it.stoppedAt == latest.stoppedAt }
    val syncing = batch.any { it.phase == TimerNotificationState.Phase.SYNCING }
    val until = latest.stoppedAt + TimerNotificationState.UNDO_WINDOW_MS
    if (now >= until && !syncing) return null
    val time = text.time(latest.stoppedAt)
    val later = batch.all { it.phase == TimerNotificationState.Phase.LATER }
    val notApplied = batch.all { it.phase == TimerNotificationState.Phase.NOT_APPLIED }
    val title =
        if (notApplied)
            s.string("timer_stop_not_applied", "Stop wasn't applied. Open Invoice Ninja to see the timer.")
        else if (later)
            HomeWidgets.fill(
                s.string("widget_stopped_syncs", "Stopped :time · syncs when you open Invoice Ninja"),
                mapOf("time" to time),
            )
        else HomeWidgets.fill(s.string("timer_stopped_at", "Stopped at :time"), mapOf("time" to time))
    val clocks =
        batch.joinToString(" · ") { s ->
          val clock = text.clock((s.stoppedAt - s.timer.runningSince) / 1000)
          if (names && s.timer.title.isNotEmpty()) "${s.timer.title} $clock" else clock
        }
    val status =
        when {
          syncing -> s.string("syncing", "Syncing…")
          batch.any { it.phase == TimerNotificationState.Phase.OFFLINE } ->
              s.string("timer_syncs_when_online", "Syncs when online")
          else -> null
        }
    return Stopped(
        stops = batch,
        title = title,
        text = listOfNotNull(clocks, status).joinToString(" · "),
        syncing = syncing,
        // Nothing was stopped, so nothing to undo.
        undo = if (now < until && !notApplied) Action.Undo(batch, s.string("undo", "Undo")) else null,
        until = until,
        openTask = batch.singleOrNull()?.timer,
    )
  }

  /** "Since 9:42 AM", "Since yesterday 11:40 PM", or the date before that. */
  private fun since(runningSince: Long): String =
      when {
        runningSince >= localMidnight ->
            HomeWidgets.fill(s.string("timer_since", "Since :time"), mapOf("time" to text.time(runningSince)))
        runningSince >= localMidnight - DAY_MS ->
            HomeWidgets.fill(
                s.string("timer_since_yesterday", "Since yesterday :time"),
                mapOf("time" to text.time(runningSince)),
            )
        else ->
            HomeWidgets.fill(s.string("timer_since", "Since :time"), mapOf("time" to text.dateTime(runningSince)))
      }

  companion object {
    /** Task and Today, as text, are re-posted this often while a timer runs. */
    const val RETEXT_EVERY_MS = 10L * 60 * 1000

    private const val DAY_MS = 24L * 60 * 60 * 1000
  }
}
