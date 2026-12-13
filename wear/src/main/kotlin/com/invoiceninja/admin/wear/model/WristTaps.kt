package com.invoiceninja.admin.wear.model

import com.invoiceninja.admin.wear.contract.Answer
import com.invoiceninja.admin.wear.contract.Built
import com.invoiceninja.admin.wear.contract.CommandBuilder
import com.invoiceninja.admin.wear.contract.RecentTask
import com.invoiceninja.admin.wear.contract.StartRef
import com.invoiceninja.admin.wear.contract.TimerRef

/**
 * Every tap the wrist can make, as the command it sends and what it shows
 * until the phone answers. Pure: the screens, the tile and the
 * notifications all build their taps here.
 */
class WristTaps(private val builder: CommandBuilder = CommandBuilder()) {

  /** A plain start of [task] at [at] (it must be offered: `wristUntil` after the tap). */
  fun start(userId: String, at: Long, task: RecentTask): WristAction {
    val built = builder.quickStart(userId, at, StartRef(task.companyId, task.taskId))
    return action(userId, built, listOf(startEffect(built.id, task, at, null)))
  }

  /** A booked start, with one of the answers the phone planned (D4). */
  fun startBooked(userId: String, at: Long, task: RecentTask, answer: Answer): WristAction {
    val booking = task.booking
    val built =
        builder.quickStart(
            userId,
            at,
            StartRef(task.companyId, task.taskId, answer.answer, booking?.start),
        )
    val since = if (answer.answer == "booking") answer.startAt ?: booking?.start ?: at else at
    return action(userId, built, listOf(startEffect(built.id, task, since, answer.answer)))
  }

  fun stop(userId: String, at: Long, timer: TimerView, stopAt: Long? = null): WristAction {
    val built = builder.stop(userId, at, ref(timer), stopAt)
    return action(userId, built, listOf(stopEffect(built.id, timer, stopAt ?: at, at)))
  }

  /** Stop both / Stop all: one command, each timer on its own guard. */
  fun stopAll(userId: String, at: Long, timers: List<TimerView>, stopAt: Long? = null): WristAction {
    val built = builder.stopAll(userId, at, timers.map(::ref), stopAt)
    return action(userId, built, timers.map { stopEffect(built.id, it, stopAt ?: at, at) })
  }

  /** Switch to [to]: the start first, the old timer stopped only if it ran. */
  fun switch(
      userId: String,
      at: Long,
      from: TimerView,
      to: RecentTask,
      answer: Answer? = null,
      switchAt: Long? = null,
  ): WristAction {
    val moment = switchAt?.let { minOf(it, at) } ?: at
    val built =
        builder.switch(
            userId,
            at,
            ref(from),
            StartRef(to.companyId, to.taskId, answer?.answer, if (answer != null) to.booking?.start else null),
            switchAt,
        )
    val since = if (answer?.answer == "booking") answer.startAt ?: to.booking?.start ?: moment else moment
    return action(
        userId,
        built,
        listOf(stopEffect(built.id, from, moment, at), startEffect(built.id, to, since, answer?.answer)),
    )
  }

  /** Cancel in the first seconds: the start's entry removed, nothing logged. */
  fun cancel(userId: String, at: Long, timer: TimerView): WristAction {
    // The phone takes a cancelStart only for a start this watch made, within 35 s.
    val start = requireNotNull(timer.wristStart) { "Cancel is only for a start this watch made" }
    val booking = bookingOf(start)
    // The start as this watch sent it: the phone matches its own result's `from`.
    val built = builder.cancelStart(userId, at, TimerRef(timer.companyId, timer.taskId, start.from), booking)
    return action(
        userId,
        built,
        listOf(Effect.Cancel(built.id, TaskRef(timer.companyId, timer.taskId), timer.runningSince)),
    )
  }

  /**
   * Wrong task?: the start taken back and [to] started at the original tap,
   * as one batch, so the time since then lands on the right task.
   */
  fun wrongTask(userId: String, at: Long, timer: TimerView, to: RecentTask): WristAction {
    val made = requireNotNull(timer.wristStart) { "Wrong task? is only for a start this watch made" }
    val original = made.at
    val cancel = builder.cancelStartMember(at, TimerRef(timer.companyId, timer.taskId, made.from), bookingOf(made))
    val start = builder.quickStartMember(original, StartRef(to.companyId, to.taskId))
    val built = builder.batch(userId, at, listOf(cancel, start))
    return action(
        userId,
        built,
        listOf(
            Effect.Cancel(cancel.id, TaskRef(timer.companyId, timer.taskId), timer.runningSince),
            startEffect(start.id, to, original, null),
        ),
    )
  }

  /**
   * Undo Stop (and Undo Stop both): the sessions run again. One command for
   * up to six (a batch's limit), more in further batches, never a throw.
   */
  fun undoStop(userId: String, at: Long, stopped: StoppedView, info: (StoppedItem) -> TimerInfo): List<WristAction> =
      stopped.items.chunked(CommandBuilder.MAX_BATCH).filter { it.isNotEmpty() }.map { items ->
        val members =
            items.map { builder.undoStopMember(at, TimerRef(it.companyId, it.taskId, it.runningSince), stopped.at) }
        val built =
            if (members.size == 1) {
              val item = items.single()
              builder.undoStop(userId, at, TimerRef(item.companyId, item.taskId, item.runningSince), stopped.at)
            } else {
              builder.batch(userId, at, members)
            }
        val effects =
            items.mapIndexed { i, item ->
              Effect.Reopen(
                  if (members.size == 1) built.id else members[i].id,
                  TaskRef(item.companyId, item.taskId),
                  item.runningSince,
                  info(item),
              )
            }
        action(userId, built, effects)
      }

  /** Change end time: Undo Stop and a stop at [stopAt], as one tap. */
  fun changeEndTime(
      userId: String,
      at: Long,
      stopped: StoppedView,
      item: StoppedItem,
      stopAt: Long,
      info: TimerInfo,
  ): WristAction {
    val timer = TimerRef(item.companyId, item.taskId, item.runningSince)
    val undo = builder.undoStopMember(at, timer, stopped.at)
    val stop = builder.stopMember(at, timer, stopAt)
    val built = builder.batch(userId, at, listOf(undo, stop))
    val task = TaskRef(item.companyId, item.taskId)
    return action(
        userId,
        built,
        listOf(
            Effect.Reopen(undo.id, task, item.runningSince, info),
            Effect.Stop(stop.id, task, item.runningSince, minOf(stopAt, at), info),
        ),
    )
  }

  fun keepGoing(userId: String, at: Long, timer: TimerView): WristAction {
    val built = builder.keepGoing(userId, at, ref(timer))
    return action(
        userId,
        built,
        listOf(Effect.Keep(built.id, TaskRef(timer.companyId, timer.taskId), timer.runningSince)),
    )
  }

  private fun action(userId: String, built: Built, effects: List<Effect>): WristAction =
      WristAction(
          id = built.id,
          kind = built.kind,
          at = built.at,
          userId = userId,
          payload = built.json,
          memberIds = built.memberIds,
          effects = effects,
      )

  private fun startEffect(commandId: String, task: RecentTask, since: Long, answer: String?): Effect.Start =
      Effect.Start(
          commandId,
          TaskRef(task.companyId, task.taskId),
          since,
          TimerInfo(task.title, task.client, task.project),
          if (answer != null) task.booking else null,
          answer,
      )

  private fun stopEffect(commandId: String, timer: TimerView, stopAt: Long, at: Long): Effect.Stop =
      Effect.Stop(
          commandId,
          TaskRef(timer.companyId, timer.taskId),
          timer.runningSince,
          minOf(maxOf(stopAt, timer.runningSince), at),
          info(timer),
      )

  private fun ref(t: TimerView) = TimerRef(t.companyId, t.taskId, t.runningSince)

  private fun bookingOf(start: WristStart?) =
      if (start?.bookedStart != null && start.bookedEnd != null) {
        com.invoiceninja.admin.wear.contract.Booking(start.bookedStart, start.bookedEnd)
      } else {
        null
      }

  companion object {
    fun info(t: TimerView) =
        TimerInfo(t.title, t.client, "", t.workedSoFar, t.estimate, t.stillOnItAt)
  }
}
