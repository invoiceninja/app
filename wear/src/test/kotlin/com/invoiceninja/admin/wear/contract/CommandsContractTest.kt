package com.invoiceninja.admin.wear.contract

import com.invoiceninja.admin.homewidgets.WatchRelayCheck
import com.invoiceninja.admin.wear.Fixtures
import com.invoiceninja.admin.wear.Fixtures.NOW
import com.invoiceninja.admin.wear.model.PhoneStatus
import com.invoiceninja.admin.wear.model.StartRow
import com.invoiceninja.admin.wear.model.WristModel
import com.invoiceninja.admin.wear.model.WristState
import com.invoiceninja.admin.wear.model.WristTaps
import java.time.ZoneId
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Every command the watch builds is one the phone's own envelope check
 * (android/app/.../WatchRelayCheck.kt, compiled into these tests) queues,
 * checked against the same golden projection the phone's tests use.
 */
class CommandsContractTest {
  private val state = JSONObject(Fixtures.text("v1_watch.json"))
  private val taps = WristTaps()
  private val zone = ZoneId.of("UTC")

  private fun ready(now: Long = NOW): WristState.Ready =
      WristModel.reduce(Fixtures.projection(), false, PhoneStatus.PRESENT, emptyList(), now, zone) as WristState.Ready

  private fun assertQueued(json: String, at: Long) {
    val verdict = WatchRelayCheck.check(json.toByteArray(), state, NOW, emptySet())
    assertEquals("$json: ${verdict.reason}", "queued", verdict.reason)
    assertEquals("watch", verdict.command!!.getString("source"))
    assertEquals(at, verdict.command!!.getLong("at"))
    assertTrue(json.toByteArray().size <= WatchRelayCheck.MAX_BYTES)
  }

  @Test
  fun `every tap the wrist makes is queued by the phone`() {
    val s = ready()
    val timer = s.single!!
    val plain = (s.starts.first { it is StartRow.Plain } as StartRow.Plain).recent
    val booked = s.starts.first { it is StartRow.Booked } as StartRow.Booked
    val at = NOW - 1000
    assertQueued(taps.stop(s.userId, at, timer).payload, at)
    assertQueued(taps.stop(s.userId, at, timer, stopAt = NOW - 600_000).payload, at)
    assertQueued(taps.stopAll(s.userId, at, listOf(timer)).payload, at)
    assertQueued(taps.start(s.userId, at, plain).payload, at)
    for (answer in booked.answers) assertQueued(taps.startBooked(s.userId, at, booked.recent, answer).payload, at)
    assertQueued(taps.switch(s.userId, at, timer, plain).payload, at)
    assertQueued(taps.switch(s.userId, at, timer, booked.recent, booked.answers[0], NOW - 60_000).payload, at)
    assertQueued(taps.keepGoing(s.userId, at, timer).payload, at)

    // A start this watch made: Cancel and Wrong task? in its first seconds.
    val start = taps.start(s.userId, NOW - 5000, plain)
    val started =
        (WristModel.reduce(Fixtures.projection(), false, PhoneStatus.PRESENT, listOf(start), NOW, zone) as WristState.Ready)
            .running.first { it.taskId == plain.taskId }
    assertQueued(taps.cancel(s.userId, at, started).payload, at)
    val wrong = JSONObject(taps.wrongTask(s.userId, at, started, booked.recent).payload)
    assertQueued(wrong.toString(), at)
    // The right task starts at the original tap, so the time lands on it.
    assertEquals(NOW - 5000, wrong.getJSONArray("commands").getJSONObject(1).getLong("at"))

    // Undo Stop and Change end time, about the stop.
    val stop = taps.stop(s.userId, NOW - 60_000, timer)
    val stopped =
        (WristModel.reduce(Fixtures.projection(), false, PhoneStatus.PRESENT, listOf(stop), NOW, zone) as WristState.Ready)
            .stopped!!
    val undo = JSONObject(taps.undoStop(s.userId, at, stopped) { com.invoiceninja.admin.wear.model.TimerInfo() }.single().payload)
    assertQueued(undo.toString(), at)
    assertEquals("undoStop", undo.getString("kind"))
    assertEquals(NOW - 60_000, undo.getLong("stoppedAt"))
    val change =
        JSONObject(
            taps.changeEndTime(s.userId, at, stopped, stopped.items.single(), NOW - 1_800_000, com.invoiceninja.admin.wear.model.TimerInfo())
                .payload,
        )
    assertQueued(change.toString(), at)
    assertEquals(listOf("undoStop", "stop"), (0 until 2).map { change.getJSONArray("commands").getJSONObject(it).getString("kind") })
  }

  @Test
  fun `a command carries the projection's runningSince and never a start kind`() {
    val s = ready()
    val stop = JSONObject(taps.stop(s.userId, NOW, s.single!!).payload)
    assertEquals(1791972000000L, stop.getLong("runningSince"))
    assertEquals("u1", stop.getString("userId"))
    assertEquals(1, stop.getInt("v"))
    assertFalse(stop.has("source"))
    assertTrue(stop.getString("id").matches(Regex("^[A-Za-z0-9-]{1,64}$")))
  }

  @Test
  fun `a stop at a time later than the tap is the tap`() {
    val s = ready()
    val stop = JSONObject(taps.stop(s.userId, NOW, s.single!!, stopAt = NOW + 60_000).payload)
    assertEquals(NOW, stop.getLong("stopAt"))
  }

  @Test
  fun `a booked start sends the answer and the booking's start`() {
    val s = ready()
    val booked = s.starts.first { it is StartRow.Booked } as StartRow.Booked
    val fromBooking = JSONObject(taps.startBooked(s.userId, NOW, booked.recent, booked.answers[0]).payload)
    assertEquals("booking", fromBooking.getString("answer"))
    assertEquals(1791975600000L, fromBooking.getLong("bookedStart"))
    val fromNow = JSONObject(taps.startBooked(s.userId, NOW, booked.recent, booked.answers[1]).payload)
    assertEquals("now", fromNow.getString("answer"))
    assertEquals(1791975600000L, fromNow.getLong("bookedStart"))
  }

  @Test
  fun `ids are unique per tap`() {
    val s = ready()
    val ids = (1..200).map { taps.stop(s.userId, NOW, s.single!!).id }.toSet()
    assertEquals(200, ids.size)
  }

  @Test(expected = IllegalArgumentException::class)
  fun `Cancel is only for a start this watch made`() {
    val s = ready()
    taps.cancel(s.userId, NOW, s.single!!)
  }

  @Test(expected = IllegalArgumentException::class)
  fun `a batch holds at most six`() {
    val b = CommandBuilder()
    val t = TimerRef("co1", "t1", 1)
    b.batch("u1", NOW, (1..7).map { b.stopMember(NOW, t) })
  }
}
