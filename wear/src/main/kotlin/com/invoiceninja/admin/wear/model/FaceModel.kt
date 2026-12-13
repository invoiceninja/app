package com.invoiceninja.admin.wear.model

import com.invoiceninja.admin.wear.contract.Durations

/**
 * What a complication shows, before it is shaped into a type (DESIGN §
 * Complications): the state by its picture and in words, never a name
 * unless the user turned names on for the face (`faceNames`), and never a
 * name under App Lock. The session counts itself ("1h 24m",
 * SHORT_DUAL_UNIT, never STOPWATCH); everything else is static until the
 * next state change. Pure.
 */
data class FaceView(
    val look: Look,
    /** Counting up from here, to the minute; else [text]. */
    val countingFrom: Long?,
    val text: String,
    /** RANGED_VALUE's ring: Task of its estimate, Today, or full for Still on it?. */
    val ring: Ring?,
    /** LONG_TEXT's line beside the clock. */
    val long: String,
    /** LONG_TEXT's title: a task name only with faceNames. */
    val title: String?,
    val description: String,
) {
  enum class Look { AWAKE, DOZE, WARY, STAMPED }

  /** The ring: [value] seconds of [max], counting on from [countingFrom] when set. */
  data class Ring(val value: Long, val max: Long, val workedBefore: Long = 0, val countingFrom: Long? = null)
}

object FaceModel {
  /** A full day's work, for Today's ring when nothing runs. */
  const val TODAY_RING_MAX = 8 * 3600L

  fun of(state: WristState, now: Long, since: (Long) -> String, time: (Long) -> String): FaceView {
    val ready = state as? WristState.Ready ?: return FaceView(FaceView.Look.DOZE, null, "–", null, "Invoice Ninja", null, "Invoice Ninja")
    val words = ready.words
    val asking = ready.stillOnIt(now)
    val newest = ready.running.firstOrNull()
    return when {
      asking != null ->
          FaceView(
              look = FaceView.Look.WARY,
              countingFrom = asking.runningSince,
              text = Durations.short(asking.sessionSeconds(now), false),
              ring = FaceView.Ring(1, 1),
              long = words["timer_still_on_it"],
              title = name(ready, asking),
              description = words["timer_still_on_it"],
          )
      ready.running.size > 1 ->
          FaceView(
              look = FaceView.Look.AWAKE,
              countingFrom = null,
              text = "×${ready.running.size}",
              ring = newest?.let(::taskRing),
              long = words.fill("timer_running_count", "count" to "${ready.running.size}"),
              title = null,
              description = words.fill("timer_running_count", "count" to "${ready.running.size}"),
          )
      newest != null ->
          FaceView(
              look = FaceView.Look.AWAKE,
              countingFrom = newest.runningSince,
              text = Durations.short(newest.sessionSeconds(now), false),
              ring = taskRing(newest),
              long = since(newest.runningSince),
              title = name(ready, newest),
              description = words["timer_running"],
          )
      ready.stopped != null -> {
        val seconds = ready.stopped.items.sumOf { it.seconds }
        val text = Durations.short(seconds, false)
        FaceView(
            look = FaceView.Look.STAMPED,
            countingFrom = null,
            text = text,
            ring = FaceView.Ring(ready.todaySeconds.coerceAtMost(TODAY_RING_MAX), TODAY_RING_MAX),
            long = words.fill("timer_stopped_at", "time" to time(ready.stopped.items.maxOf { it.stopAt })),
            title = null,
            description = words.fill("timer_stopped_at", "time" to time(ready.stopped.items.maxOf { it.stopAt })),
        )
      }
      else -> {
        val today = Durations.short(ready.todaySeconds, false)
        FaceView(
            look = FaceView.Look.DOZE,
            countingFrom = null,
            text = today,
            ring = FaceView.Ring(ready.todaySeconds.coerceAtMost(TODAY_RING_MAX), TODAY_RING_MAX),
            long = "${words["today"]} $today",
            title = null,
            description = "${words["today"]} $today",
        )
      }
    }
  }

  private fun name(state: WristState.Ready, timer: TimerView): String? =
      if (state.faceNames && state.names && timer.title.isNotEmpty()) timer.title else null

  private fun taskRing(timer: TimerView): FaceView.Ring? {
    val estimate = timer.estimate ?: return null
    return FaceView.Ring(timer.workedSoFar, estimate, timer.workedSoFar, timer.runningSince)
  }
}
