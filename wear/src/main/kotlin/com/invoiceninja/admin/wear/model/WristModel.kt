package com.invoiceninja.admin.wear.model

import com.invoiceninja.admin.wear.contract.CommandResult
import com.invoiceninja.admin.wear.contract.DrainReply
import com.invoiceninja.admin.wear.contract.Projection
import com.invoiceninja.admin.wear.contract.Reply
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId

/** Whether a phone with Invoice Ninja is around (CapabilityClient). */
enum class PhoneStatus {
  UNKNOWN,

  /** No node at all: looking. */
  NONE,

  /** A phone, without the app's `invoice_ninja_phone` capability. */
  NO_APP,

  PRESENT,
}

/**
 * The wrist's one reducer: the phone's last projection, overlaid with the
 * taps it hasn't caught up with, as of [now]. Everything the app, the tile,
 * the complications and the notifications show comes from here. Pure.
 */
object WristModel {
  /** Names and recents go after this long without word from the phone (DESIGN § D1). */
  const val FORGET_AFTER_MS = 7 * 24 * 3600 * 1000L

  /** A tap the phone never answered is dropped after the relay's own limit. */
  const val ACTION_MAX_AGE_MS = 7 * 24 * 3600 * 1000L

  /** Answered taps are kept a day, for "where your time is" and the Undo window. */
  const val ANSWERED_KEPT_MS = 24 * 3600 * 1000L

  /** "Still looking" after a minute without a projection. */
  const val STILL_LOOKING_AFTER_MS = 60_000L

  fun reduce(
      projection: Projection?,
      tooNew: Boolean,
      phone: PhoneStatus,
      actions: List<WristAction>,
      now: Long,
      zone: ZoneId,
      lookingSince: Long? = null,
  ): WristState {
    if (tooNew) return WristState.UpdatePhone
    if (projection == null) {
      if (phone == PhoneStatus.NO_APP) return WristState.NoPhoneApp
      val still = lookingSince != null && now - lookingSince >= STILL_LOOKING_AFTER_MS
      return WristState.Looking(still)
    }
    val userId = projection.userId
    if (!projection.signedIn || userId == null) return WristState.SignedOut

    val mine = actions.filter { it.userId == userId }.sortedBy { it.at }
    val block = projection.timer
    // The phone's timers, then every tap it hasn't caught up with, in tap order.
    val running = mutableListOf<TimerView>()
    for (t in block?.timers.orEmpty()) {
      running +=
          TimerView(
              companyId = t.companyId,
              taskId = t.taskId,
              title = t.title,
              client = t.client,
              companyName = projection.companyName(t.companyId),
              runningSince = t.runningSince,
              workedSoFar = t.workedSoFar,
              estimate = t.estimate,
              canStop = t.canStop,
              inForm = t.inForm,
              stillOnItAt = t.stillOnItAt,
              wristStart = null,
          )
    }
    // Sessions stopped on the wrist and not yet in the phone's todayDone, by session.
    val stoppedHere = mutableMapOf<Pair<TaskRef, Long>, Long>()
    val midnight = LocalDate.now(Clock(now, zone)).atStartOfDay(zone).toInstant().toEpochMilli()
    for (action in mine) {
      for (effect in action.effects) {
        if (!action.shows(effect)) continue
        val index = running.indexOfFirst { it.companyId == effect.task.companyId && it.taskId == effect.task.taskId }
        when (effect) {
          is Effect.Start ->
              if (index < 0) {
                running.add(
                    0,
                    TimerView(
                        companyId = effect.task.companyId,
                        taskId = effect.task.taskId,
                        title = effect.info.title,
                        client = effect.info.client,
                        companyName = projection.companyName(effect.task.companyId),
                        runningSince = effect.runningSince,
                        workedSoFar = effect.info.workedSoFar,
                        estimate = effect.info.estimate,
                        canStop = true,
                        inForm = false,
                        stillOnItAt = block?.stillOnItAfter?.let { effect.runningSince + it * 1000 },
                        wristStart = wristStart(action, effect),
                    ),
                )
              } else if (running[index].wristStart == null && running[index].runningSince == effect.runningSince) {
                // The phone shows it already, from this very start.
                running[index] =
                    running[index].copy(wristStart = wristStart(action, effect))
              }
          is Effect.Stop ->
              if (index >= 0) {
                running.removeAt(index)
                stoppedHere[effect.task to effect.runningSince] = effect.stopAt
              }
          is Effect.Cancel -> if (index >= 0) running.removeAt(index)
          is Effect.Reopen -> {
              // Undone: the session runs again, so it isn't done time too.
              stoppedHere.remove(effect.task to effect.runningSince)
              if (index < 0) {
                running.add(
                    0,
                    TimerView(
                        companyId = effect.task.companyId,
                        taskId = effect.task.taskId,
                        title = effect.info.title,
                        client = effect.info.client,
                        companyName = projection.companyName(effect.task.companyId),
                        runningSince = effect.runningSince,
                        workedSoFar = effect.info.workedSoFar,
                        estimate = effect.info.estimate,
                        canStop = true,
                        inForm = false,
                        stillOnItAt = effect.info.stillOnItAt,
                        wristStart = null,
                    ),
                )
              }
          }
          is Effect.Keep ->
              if (index >= 0) {
                val after = block?.stillOnItAfter
                running[index] = running[index].copy(stillOnItAt = after?.let { action.at + it * 1000 })
              }
        }
      }
    }

    // This watch's start keeps its Wrong task? / Cancel for its window even
    // once the phone's projection shows it, so the edge never turns into Stop
    // under the finger (the phone answers in seconds).
    for (action in mine) {
      if (now - action.at !in 0 until NextChange.WRONG_TASK_TALKBACK_MS || action.delivery == Delivery.REFUSED) continue
      for (effect in action.effects.filterIsInstance<Effect.Start>()) {
        val result = action.resultFor(effect.commandId)
        if (result?.refused == true) continue
        val i = running.indexOfFirst { it.companyId == effect.task.companyId && it.taskId == effect.task.taskId }
        if (i < 0 || running[i].wristStart != null) continue
        val since = running[i].runningSince
        if (since != effect.runningSince && since != result?.runningSince) continue
        running[i] = running[i].copy(wristStart = wristStart(action, effect))
      }
    }

    // Today: finished today, plus each running timer's share since midnight.
    val today = LocalDate.now(Clock(now, zone)).toString()
    val done = if (block?.day == today) block.todayDone else 0L
    val todaySeconds =
        done +
            stoppedHere.entries.sumOf { (key, stopAt) -> ((stopAt - maxOf(key.second, midnight)) / 1000).coerceAtLeast(0) } +
            running.sumOf { ((now - maxOf(it.runningSince, midnight)) / 1000).coerceAtLeast(0) }

    val runningTasks = running.map { it.companyId to it.taskId }.toSet()
    val starts = startRows(projection, runningTasks, now)
    val asOf =
        if (running.isEmpty() && starts.isNotEmpty() && starts.none { it.startable(now) }) {
          projection.writtenAt
        } else {
          null
        }

    return WristState.Ready(
        userId = userId,
        names = projection.names,
        faceNames = projection.faceNames,
        rtl = projection.rtl,
        words = Words(projection.strings),
        activeCompanyName = projection.activeCompanyId?.let(projection::companyName).orEmpty(),
        multiCompany = running.map { it.companyId }.toSet().size > 1,
        severalCompanies = projection.companies.size > 1,
        running = running,
        stopped = stopped(mine, runningTasks, now),
        starts = starts,
        todaySeconds = todaySeconds,
        // Not yet on the phone: no verdict, no result, no projection showing it.
        waiting =
            mine.count {
              (it.delivery == Delivery.UNSENT || it.delivery == Delivery.SENT) && !it.caughtUp && it.results.isEmpty()
            },
        asOf = asOf,
        stillOnItAfter = block?.stillOnItAfter,
        notices = notices(mine, projection, now),
    )
  }

  private fun startRows(projection: Projection, running: Set<Pair<String, String>>, now: Long): List<StartRow> {
    val recent = projection.timer?.recent.orEmpty().filter { (it.companyId to it.taskId) !in running }
    if (!projection.names) {
      // App Lock: one Resume last task, with its company and stop time.
      val last = recent.firstOrNull() ?: return emptyList()
      return listOf(
          StartRow.ResumeLast(
              last,
              projection.companyName(last.companyId),
              startable = last.answers.isEmpty() && (last.wristUntil ?: 0) > now,
          ),
      )
    }
    return recent.map { r ->
      val answers = r.answers.filter { now < it.wristUntil }
      when {
        r.answers.isNotEmpty() ->
            if (answers.isNotEmpty() && r.booking != null) StartRow.Booked(r, answers) else StartRow.NeedsPhone(r)
        r.wristUntil != null && now < r.wristUntil -> StartRow.Plain(r, r.wristUntil)
        else -> StartRow.NeedsPhone(r)
      }
    }
  }

  private fun StartRow.startable(now: Long): Boolean =
      when (this) {
        is StartRow.Plain -> now < wristUntil
        is StartRow.Booked -> answers.any { now < it.wristUntil }
        is StartRow.ResumeLast -> startable
        is StartRow.NeedsPhone -> false
      }

  /** The newest wrist stop of the last 15 minutes whose timers aren't running again. */
  private fun stopped(actions: List<WristAction>, running: Set<Pair<String, String>>, now: Long): StoppedView? {
    for (action in actions.asReversed()) {
      if (now - action.at > StoppedView.UNDO_WINDOW_MS) break
      val stops = action.effects.filterIsInstance<Effect.Stop>()
      if (stops.isEmpty()) continue
      if (action.delivery == Delivery.REFUSED) continue
      if (stops.any { action.resultFor(it.commandId)?.refused == true }) continue
      // Undone, or the start that followed a switch: a later reopen of the same session.
      val reopened =
          actions.any { later ->
            later.at >= action.at &&
                later.delivery != Delivery.REFUSED &&
                later.effects.any { e ->
                  e is Effect.Reopen &&
                      later.resultFor(e.commandId)?.refused != true &&
                      stops.any { it.task == e.task && it.runningSince == e.runningSince }
                }
          }
      if (reopened) {
        // A Change end time is a reopen and a new stop in one batch: it is the card now.
        if (action.effects.none { it is Effect.Reopen }) continue
      }
      val items =
          stops.filter { (it.task.companyId to it.task.taskId) !in running }.map {
            StoppedItem(it.task.companyId, it.task.taskId, it.info.title, it.info.client, it.runningSince, it.stopAt)
          }
      if (items.isEmpty()) continue
      return StoppedView(action.id, action.at, items, where(action, stops.first().commandId))
    }
    return null
  }

  private fun notices(actions: List<WristAction>, projection: Projection, now: Long): List<Notice> {
    val out = mutableListOf<Notice>()
    for (action in actions) {
      if (action.notified) continue
      // Start first: a refused switch is one notice, as the start it didn't make.
      for (effect in action.effects.sortedBy { it !is Effect.Start }) {
        if (out.any { it.actionId == action.id && it.commandId == effect.commandId }) continue
        val result = action.resultFor(effect.commandId)
        val envelopeRefused = action.delivery == Delivery.REFUSED
        if (result?.refused != true && !envelopeRefused) continue
        val reason =
            result?.reason?.takeIf { it in REASONS }
                ?: when {
                  result != null -> "missing"
                  action.refusal == "expired" -> "expired"
                  // The relay's own refusal: the command never got as far as the app.
                  else -> "unreachable"
                }
        val title =
            when (effect) {
              is Effect.Start -> effect.info.title
              is Effect.Stop -> effect.info.title
              is Effect.Reopen -> effect.info.title
              else -> ""
            }
        val (from, to) =
            when (effect) {
              is Effect.Start -> {
                // A refused start: until the watch's own stop of it, or now.
                val from = result?.from ?: effect.runningSince
                val end =
                    actions
                        .flatMap { a -> a.effects.filterIsInstance<Effect.Stop>().filter { a.at >= action.at } }
                        .firstOrNull { it.task == effect.task && it.runningSince == effect.runningSince }
                        ?.stopAt
                from to (result?.to ?: end ?: now)
              }
              is Effect.Stop -> (result?.from ?: effect.runningSince) to (result?.to ?: effect.stopAt)
              is Effect.Reopen -> (result?.from ?: effect.runningSince) to (result?.to ?: now)
              // A Cancel or a Keep going refused leaves no time unrecorded.
              else -> continue
            }
        out +=
            Notice(
                actionId = action.id,
                commandId = effect.commandId,
                companyId = effect.task.companyId,
                taskId = effect.task.taskId,
                title = title,
                companyName = projection.companyName(effect.task.companyId),
                reason = reason,
                from = from,
                to = maxOf(from, to),
            )
      }
    }
    return out
  }

  private val REASONS = setOf("changed", "expired", "not_allowed", "booking", "missing", "unreadable")

  private fun wristStart(action: WristAction, effect: Effect.Start) =
      WristStart(
          actionId = action.id,
          at = action.at,
          answer = effect.answer,
          bookedStart = effect.booking?.start,
          bookedEnd = effect.booking?.end,
          where = where(action, effect.commandId),
          from = effect.runningSince,
      )

  /** Where [commandId]'s time is. */
  fun where(action: WristAction, commandId: String): Where {
    val result = action.resultFor(commandId)
    return when {
      action.delivery == Delivery.REFUSED || result?.refused == true -> Where.NOT_RECORDED
      result != null ->
          when (result.outcome) {
            CommandResult.OUTCOME_WAITING -> Where.ON_PHONE
            CommandResult.OUTCOME_SKIPPED -> Where.SAVED
            else -> if (result.saved == true) Where.SAVED else Where.ON_PHONE
          }
      action.delivery == Delivery.QUEUED -> Where.SYNCING
      else -> Where.WAITING_FOR_PHONE
    }
  }

  // ---- Folding what the phone says into the taps ----

  /**
   * A new projection: its results join the taps they answer, and a tap
   * whose every result it lists is caught up (the projection shows it).
   * Taps for another user go (signed out or a different user: kept for
   * this user only), and old ones are pruned.
   */
  fun absorbProjection(actions: List<WristAction>, projection: Projection, now: Long): List<WristAction> {
    val byId = projection.results.associateBy { it.id }
    return prune(
        actions.map { a ->
          val results = a.results + a.resultIds.mapNotNull { byId[it] }.associateBy { it.id }
          // `waiting` (another company's, applied once it is active) isn't
          // in the projection yet: the tap keeps showing until it is.
          fun settled(id: String) = byId[id]?.let { it.outcome != CommandResult.OUTCOME_WAITING } == true
          val caughtUp =
              a.caughtUp || settled(a.id) || (a.memberIds.isNotEmpty() && a.memberIds.all(::settled))
          a.copy(results = results, caughtUp = caughtUp)
        },
        projection,
        now,
    )
  }

  /** The drain's results, at once (Android): they answer taps, but the projection is older. */
  fun absorbDrain(actions: List<WristAction>, drain: DrainReply): List<WristAction> {
    if (drain.unknown) return actions
    val byId = drain.results.associateBy { it.id }
    return actions.map { a ->
      val found = a.resultIds.mapNotNull { byId[it] }
      if (found.isEmpty()) {
        a
      } else {
        a.copy(results = a.results + found.associateBy { it.id }, delivery = maxDelivery(a.delivery, Delivery.QUEUED))
      }
    }
  }

  /**
   * The relay's verdict: `queued` (a duplicate too) means on the phone;
   * `wrongUser` and `notWritten` are tried again later (signed out for now,
   * or a full disk); anything else wrote nothing.
   */
  fun absorbReply(actions: List<WristAction>, reply: Reply): List<WristAction> =
      actions.map { a ->
        if (a.id != reply.id) {
          a
        } else if (reply.queued) {
          a.copy(delivery = maxDelivery(a.delivery, Delivery.QUEUED))
        } else if (reply.reason == "wrongUser" || reply.reason == "notWritten") {
          if (a.delivery == Delivery.QUEUED) a else a.copy(delivery = Delivery.UNSENT)
        } else {
          if (a.delivery == Delivery.QUEUED) a else a.copy(delivery = Delivery.REFUSED, refusal = reply.reason)
        }
      }

  fun prune(actions: List<WristAction>, projection: Projection?, now: Long): List<WristAction> =
      actions.filter { a ->
        val age = now - a.at
        when {
          projection != null && projection.signedIn && projection.userId != null && a.userId != projection.userId ->
              false
          age > ACTION_MAX_AGE_MS -> false
          (a.caughtUp || a.delivery == Delivery.REFUSED) && a.notifiedOrNothingToSay() && age > ANSWERED_KEPT_MS ->
              false
          else -> true
        }
      }

  private fun WristAction.notifiedOrNothingToSay(): Boolean = notified || results.values.none { it.refused }

  private fun maxDelivery(a: Delivery, b: Delivery): Delivery =
      if (a == Delivery.REFUSED) a else if (a.ordinal >= b.ordinal) a else b

  /** A [java.time.Clock] at [now], so the day is the watch's local day at that moment. */
  private class Clock(private val now: Long, private val zone: ZoneId) : java.time.Clock() {
    override fun getZone(): ZoneId = zone

    override fun withZone(zone: ZoneId): java.time.Clock = Clock(now, zone)

    override fun instant(): Instant = Instant.ofEpochMilli(now)
  }
}
