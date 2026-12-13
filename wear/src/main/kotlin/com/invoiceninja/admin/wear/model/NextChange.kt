package com.invoiceninja.admin.wear.model

import java.time.Instant
import java.time.ZoneId

/**
 * The surfaces outside the app carry timeline entries only at state changes
 * (DESIGN § Complications): a start's first seconds ending, Still on it?,
 * the Undo window closing, midnight. This is the next one after [now], for
 * the one alarm that refreshes them; the clocks themselves are the system's.
 */
object NextChange {
  /** The first seconds after a wrist start (D12); 30 s with TalkBack, which the tile can't know. */
  const val WRONG_TASK_MS = 10_000L
  const val WRONG_TASK_TALKBACK_MS = 30_000L

  fun after(state: WristState, now: Long, zone: ZoneId): Long? {
    if (state !is WristState.Ready) return null
    val candidates = mutableListOf<Long>()
    for (t in state.running) {
      t.stillOnItAt?.let { candidates += it }
      t.wristStart?.let { candidates += it.at + WRONG_TASK_MS; candidates += it.at + WRONG_TASK_TALKBACK_MS }
    }
    state.stopped?.let {
      candidates += it.undoArmedAt
      candidates += it.undoUntil
    }
    for (row in state.starts) {
      when (row) {
        is StartRow.Plain -> candidates += row.wristUntil
        is StartRow.Booked -> row.answers.forEach { candidates += it.wristUntil }
        else -> {}
      }
    }
    candidates +=
        Instant.ofEpochMilli(now).atZone(zone).toLocalDate().plusDays(1).atStartOfDay(zone).toInstant().toEpochMilli()
    return candidates.filter { it > now }.minOrNull()
  }
}
