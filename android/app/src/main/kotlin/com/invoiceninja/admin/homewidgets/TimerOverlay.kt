package com.invoiceninja.admin.homewidgets

/**
 * The block's running timers as the user last changed them here, before the
 * app has written a snapshot after it (docs/timer-everywhere.md): a session
 * with a Stop queued or tapped here is left out, one an Undo Stop of ours
 * brought back is put back, and one a Resume of the Quick Settings tile
 * started is shown from its tap. The timer notification and the tile both
 * read it, so they never disagree. Pure: `TimerNotificationModelTest`,
 * `TimerTileModelTest`.
 */
class TimerOverlay(
    private val block: TimerBlock,
    private val state: TimerNotificationState,
    /** `WidgetStore.stopKey`s of every stop still queued (a widget's or ours). */
    private val pendingStops: Set<String>,
    /** The ids of every command still queued. */
    private val queued: Set<String>,
    /** When the app wrote the snapshot, epoch ms. */
    private val writtenAt: Long,
) {
  /** Whether the snapshot was written after [at] — and so already knows of it. */
  private fun writtenAfter(at: Long): Boolean = writtenAt > at

  /** Sessions a Stop of ours still hides: until the app has written after it. */
  val stoppedHere: Map<String, TimerNotificationState.StopRecord> =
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
  fun hidden(t: TimerBlock.Timer): Boolean =
      t.sessionKey !in undoneHere &&
          (WidgetStore.stopKey(t.taskId, t.runningSince) in pendingStops || t.sessionKey in stoppedHere)

  /** The block's timers not stopped here. */
  val listed: List<TimerBlock.Timer> = block.timers.filterNot(::hidden)

  /**
   * An Undo Stop the app hasn't written a snapshot after: the timer runs
   * again, as it was shown, until the snapshot says otherwise.
   */
  val restored: List<TimerBlock.Timer> =
      state.stops
          .filter { s ->
            s.undoneAt != null &&
                !writtenAfter(s.undoneAt) &&
                block.timers.none { it.sessionKey == s.timer.sessionKey }
          }
          .map { it.timer }

  /**
   * A Resume tapped here, shown running from the tap while its command is
   * queued or the snapshot predates the tap; never one the app refused, one
   * stopped here since, or a task the block already lists running.
   */
  val startedHere: List<TimerBlock.Timer> =
      state.starts
          .filter { s ->
            !s.refused &&
                (s.id in queued || !writtenAfter(s.startedAt)) &&
                block.timers.none { it.companyId == s.timer.companyId && it.taskId == s.timer.taskId } &&
                // Stopped here since: by the tap's time or by where the app
                // said it began, whichever the Stop named.
                state.stops.none { st ->
                  st.undoneAt == null &&
                      st.stoppedAt >= s.startedAt &&
                      st.timer.companyId == s.timer.companyId &&
                      st.timer.taskId == s.timer.taskId
                }
          }
          .map { it.timer }
          .filterNot(::hidden)

  /** What runs, newest first. */
  val timers: List<TimerBlock.Timer> =
      (listed + restored + startedHere).distinctBy { it.sessionKey }.sortedByDescending { it.runningSince }

  /**
   * Every running timer, of which [timers] may be the newest few: the
   * block's count less what is stopped here, plus each session shown here
   * that the block doesn't list (counted once, though an Undo Stop and a
   * Resume may both name it).
   */
  val count: Int =
      maxOf(timers.size, block.runningCount - (block.timers.size - listed.size) + (timers.size - listed.size))
}
