package com.invoiceninja.admin.homewidgets

/**
 * What the Quick Settings tile "Task timer" shows and what a tap on it does
 * (docs/timer-everywhere.md § The Quick Settings tile), worked out from the
 * snapshot's `timer` block, the commands still queued and the notification's
 * own record of its taps ([TimerOverlay]) — plain data, tested on the JVM
 * (`TimerTileModelTest`); `TimerQuickSettingsTile` draws it and acts on it.
 *
 * It never names a task on a locked phone (the shade sits on the Lock
 * Screen, readable by whoever holds it) or under App Lock (the block then has
 * no names): it says only the state, as the iPhone's Control does.
 */
class TimerTileModel(
    private val snapshot: WidgetSnapshot?,
    private val state: TimerNotificationState,
    /** `WidgetStore.stopKey`s of every stop still queued. */
    private val pendingStops: Set<String>,
    /** The ids of every command still queued. */
    private val queued: Set<String>,
    private val now: Long,
    /** The start of the device's day, epoch ms. */
    private val localMidnight: Long,
    /** `TileService.isLocked()`: the shade is on the Lock Screen. */
    private val locked: Boolean,
    private val text: TimerNotificationModel.TimerText,
    /** The words shown before the app has written a snapshot, in the device's language. */
    private val words: Words,
) {
  /** Native strings, for the states with no snapshot to read words from. */
  data class Words(val signIn: String, val openApp: String, val updateApp: String)

  /** What a tap does. */
  sealed class Tap {
    /** Stops [timers] at the tap: the notification's Stop (`TimerActions.stop`). */
    data class Stop(val timers: List<TimerBlock.Timer>) : Tap()

    /** Queues a `quickStart` of [recent] (source `tile`); a locked phone unlocks first. */
    data class Resume(val recent: TimerBlock.Recent) : Tap()

    /** Opens the app on [route] in [companyId] ("" for the active one). */
    data class Open(val route: String, val companyId: String) : Tap()

    /** Opens the app as it is (signed out, no snapshot, a block too new). */
    object OpenApp : Tap()

    /** Just after a Stop or a Resume: a double tap never undoes the first. */
    object Ignore : Tap()
  }

  /** What a screen reader says the tap does (`Tile.stateDescription`). */
  enum class Says {
    STOPS,
    RESUMES,
    OPENS,
  }

  data class Tile(
      /** `Tile.STATE_ACTIVE` while a timer runs, else inactive; never unavailable. */
      val active: Boolean,
      /** Under the label "Task timer" (Android 10+). */
      val subtitle: String,
      val says: Says,
      val tap: Tap,
  )

  private fun string(key: String, fallback: String): String = snapshot?.string(key, fallback) ?: fallback

  private fun opens(subtitle: String) = Tile(false, subtitle, Says.OPENS, Tap.OpenApp)

  fun tile(): Tile {
    val snapshot = snapshot ?: return opens(words.openApp)
    if (snapshot.tooNew) return opens(words.updateApp)
    if (!snapshot.signedIn || snapshot.userId.isEmpty()) return opens(words.signIn)
    val block = snapshot.timer
    if (block != null && block.tooNew) return opens(words.updateApp)
    // Written before the tile was added (or by an older app): the app fills
    // it once it knows, at its next run.
    if (block == null || !block.filled) return opens(words.openApp)

    val overlay = TimerOverlay(block, state, pendingStops, queued, snapshot.writtenAt)
    val names = block.names && !snapshot.appLock && !locked
    val lastTap =
        listOfNotNull(
                state.stops.filter { it.undoneAt == null }.maxOfOrNull { it.stoppedAt },
                state.starts.maxOfOrNull { it.startedAt },
            )
            .maxOrNull()
    val guarded = lastTap != null && now >= lastTap && now - lastTap < GUARD_MS

    val timers = overlay.timers
    if (timers.isNotEmpty()) {
      val count = overlay.count
      val single = if (timers.size == 1 && count == 1) timers.single() else null
      val stoppable = timers.filter { it.canStop && !it.inForm }
      if (stoppable.isEmpty()) {
        // Open in its form, or not the user's to stop: the app opens on it.
        val open = timers.firstOrNull { it.inForm } ?: timers.first()
        return Tile(
            active = true,
            subtitle = string("timer_open_task", "Open task"),
            says = Says.OPENS,
            tap = if (guarded) Tap.Ignore else Tap.Open(HomeWidgets.taskRoute(open.taskId), open.companyId),
        )
      }
      val subtitle =
          when {
            single == null ->
                HomeWidgets.fill(string("timer_running_short", ":count running"), mapOf("count" to "$count"))
            names && single.title.isNotEmpty() -> single.title
            else -> since(single.runningSince)
          }
      return Tile(
          active = true,
          subtitle = subtitle,
          says = Says.STOPS,
          // Every own timer the block lists that may be stopped, at one tap
          // time (D8), as the iPhone's Stop My Timer.
          tap = if (guarded) Tap.Ignore else Tap.Stop(stoppable),
      )
    }

    // Nothing runs: Resume the last task when the app worked it out as a
    // quick start (the active company's only), else open the app on it.
    // After a Stop made here the snapshot's recent list predates it (the
    // stopped task isn't in it), so its first task is not what a Resume
    // means: the app opens on the task just stopped instead.
    val lastStop = overlay.stoppedHere.values.maxByOrNull { it.stoppedAt }
    val recent = block.recent.firstOrNull()
    val until = recent?.quickUntil
    val quick =
        lastStop == null &&
            recent != null &&
            until != null &&
            now < until &&
            recent.companyId == snapshot.activeCompanyId
    val stopped =
        state.stops
            .filter { it.undoneAt == null && now >= it.stoppedAt && now - it.stoppedAt < STOPPED_SHOWN_MS }
            .maxByOrNull { it.stoppedAt }
    val subtitle =
        when {
          stopped != null ->
              HomeWidgets.fill(string("timer_stopped_at", "Stopped at :time"), mapOf("time" to text.time(stopped.stoppedAt)))
          quick && names && recent!!.title.isNotEmpty() ->
              HomeWidgets.fill(string("timer_resume_task", "Resume :task"), mapOf("task" to recent.title))
          quick -> string("tile_resume", "Resume")
          else -> string("timer_choose_task", "Choose task")
        }
    val tap =
        when {
          guarded -> Tap.Ignore
          quick -> Tap.Resume(recent!!)
          lastStop != null -> Tap.Open(HomeWidgets.taskRoute(lastStop.timer.taskId), lastStop.timer.companyId)
          // A booking, a task that can't start here, a validity past: the
          // app opens on it and asks there (`TimerIntentsCore.controlLink`).
          recent != null -> Tap.Open(HomeWidgets.taskRoute(recent.taskId), recent.companyId)
          else -> Tap.Open("/tasks", "")
        }
    return Tile(
        active = false,
        subtitle = subtitle,
        says = if (quick) Says.RESUMES else Says.OPENS,
        tap = tap,
    )
  }

  /** "Since 9:42 AM", "Since yesterday 11:40 PM", or the date before that. */
  private fun since(runningSince: Long): String =
      when {
        runningSince >= localMidnight ->
            HomeWidgets.fill(string("timer_since", "Since :time"), mapOf("time" to text.time(runningSince)))
        runningSince >= localMidnight - DAY_MS ->
            HomeWidgets.fill(string("timer_since_yesterday", "Since yesterday :time"), mapOf("time" to text.time(runningSince)))
        else -> HomeWidgets.fill(string("timer_since", "Since :time"), mapOf("time" to text.dateTime(runningSince)))
      }

  companion object {
    /** A tap this soon after a Stop or a Resume tapped anywhere here is ignored. */
    const val GUARD_MS = 2_000L

    /** How long the tile says "Stopped at 11:06 AM" after a Stop. */
    const val STOPPED_SHOWN_MS = 60_000L

    private const val DAY_MS = 24L * 60 * 60 * 1000
  }
}
