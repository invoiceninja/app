package com.invoiceninja.admin.wear.model

import com.invoiceninja.admin.wear.Fixtures
import com.invoiceninja.admin.wear.Fixtures.NOW
import com.invoiceninja.admin.wear.contract.CommandResult
import com.invoiceninja.admin.wear.contract.Decoded
import com.invoiceninja.admin.wear.contract.DrainReply
import com.invoiceninja.admin.wear.contract.Projection
import com.invoiceninja.admin.wear.contract.ProjectionCodec
import com.invoiceninja.admin.wear.contract.Reply
import java.time.ZoneId
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** The wrist's reducer: the phone's projection plus the taps it hasn't caught up with. */
class WristModelTest {
  private val zone = ZoneId.of("UTC")
  private val taps = WristTaps()
  private val base = Fixtures.projection()

  private fun reduce(
      actions: List<WristAction> = emptyList(),
      now: Long = NOW,
      projection: Projection? = base,
  ): WristState = WristModel.reduce(projection, false, PhoneStatus.PRESENT, actions, now, zone)

  private fun ready(actions: List<WristAction> = emptyList(), now: Long = NOW, projection: Projection = base) =
      reduce(actions, now, projection) as WristState.Ready

  private fun result(id: String, outcome: String, reason: String? = null, saved: Boolean? = null, from: Long? = null, to: Long? = null) =
      CommandResult(id, "x", outcome, reason, NOW, "co1", "t1", from, to, null, saved, NOW)

  private fun projectionWith(json: JSONObject.() -> Unit): Projection {
    val o = JSONObject(Fixtures.text("v1_watch.json"))
    o.json()
    return (ProjectionCodec.decode(o.toString()) as Decoded.Ok).projection
  }

  @Test
  fun `before anything, the watch looks for its phone`() {
    assertEquals(WristState.Looking(false), reduce(projection = null))
    assertEquals(
        WristState.Looking(true),
        WristModel.reduce(null, false, PhoneStatus.NONE, emptyList(), NOW, zone, lookingSince = NOW - 61_000),
    )
    assertEquals(WristState.NoPhoneApp, WristModel.reduce(null, false, PhoneStatus.NO_APP, emptyList(), NOW, zone))
    assertEquals(WristState.UpdatePhone, WristModel.reduce(base, true, PhoneStatus.PRESENT, emptyList(), NOW, zone))
    assertEquals(WristState.SignedOut, reduce(projection = Fixtures.projection("v1_watch_signed_out.json")))
  }

  @Test
  fun `the phone's timer, with Today and its figures`() {
    val s = ready()
    val t = s.single!!
    assertEquals("Homepage hero redesign", t.title)
    assertEquals("Bramble & Oak Coffee", t.client)
    assertEquals(5400, t.sessionSeconds(NOW))
    assertEquals(7800 + 5400, t.taskSeconds(NOW))
    // Today = finished today + the running share since midnight.
    assertEquals(3600L + 5400, s.todaySeconds)
    assertNull(s.stillOnIt(NOW))
    assertNotNull(s.stillOnIt(1791993600000L))
    assertFalse(s.multiCompany)
    assertTrue(s.severalCompanies)
    assertEquals("Dev's Electric", s.activeCompanyName)
  }

  @Test
  fun `a trimmed company list of two still reads as several companies`() {
    // The phone trims companies nothing names from a projection over its
    // size limit, but never a list of several below two: "Today (all)" is
    // read from the list's length.
    val trimmed = projectionWith {
      put("companies", org.json.JSONArray().put(JSONObject().put("id", "co1").put("name", "Dev's Electric"))
          .put(JSONObject().put("id", "c0").put("name", "Company 0")))
    }
    assertTrue(ready(projection = trimmed).severalCompanies)
    val one = projectionWith {
      put("companies", org.json.JSONArray().put(JSONObject().put("id", "co1").put("name", "Dev's Electric")))
    }
    assertFalse(ready(projection = one).severalCompanies)
  }

  @Test
  fun `the start list - booked answers, plain starts, and what needs the phone`() {
    val s = ready()
    assertEquals(3, s.starts.size)
    assertTrue(s.starts[0] is StartRow.Booked)
    assertEquals(2, (s.starts[0] as StartRow.Booked).answers.size)
    assertTrue(s.starts[1] is StartRow.Plain)
    assertTrue(s.starts[2] is StartRow.NeedsPhone)
    // Past every wristUntil: nothing starts on the wrist, and it says as of when.
    val later = 1792105200000L + 1
    val stale = ready(now = later, projection = projectionWith { getJSONObject("timer").put("timers", org.json.JSONArray()) })
    assertTrue(stale.starts.all { it is StartRow.NeedsPhone })
    assertEquals(NOW, stale.asOf)
  }

  @Test
  fun `App Lock - one Resume last task, no names`() {
    val s = ready(projection = Fixtures.projection("v1_watch_locked.json"))
    assertFalse(s.names)
    assertEquals("", s.single!!.title)
    val row = s.starts.single() as StartRow.ResumeLast
    assertEquals("Dev's Electric", row.companyName)
  }

  @Test
  fun `a wrist start runs at once, from the tap, and is answered in place`() {
    val plain = (ready().starts[1] as StartRow.Plain).recent
    val start = taps.start("u1", NOW - 3000, plain)
    var s = ready(listOf(start))
    val started = s.running.first()
    assertEquals("t2", started.taskId)
    assertEquals(NOW - 3000, started.runningSince)
    assertEquals(Where.WAITING_FOR_PHONE, started.wristStart!!.where)
    assertEquals(1, s.waiting)
    assertEquals(2, s.running.size)
    // The relay took it.
    val queued = WristModel.absorbReply(listOf(start), Reply(start.id, true, null))
    s = ready(queued)
    assertEquals(Where.SYNCING, s.running.first().wristStart!!.where)
    assertEquals(0, s.waiting)
    // Applied on the phone, not yet on the server; then saved.
    val applied = WristModel.absorbDrain(queued, DrainReply(false, true, false, 0, 1, listOf(result(start.id, "applied", saved = false))))
    assertEquals(Where.ON_PHONE, ready(applied).running.first().wristStart!!.where)
    // The drain's projection-less answer doesn't take the timer off the screen.
    assertEquals(2, ready(applied).running.size)
  }

  @Test
  fun `a start the projection shows is caught up and the projection speaks for it`() {
    val plain = (ready().starts[1] as StartRow.Plain).recent
    val start = taps.start("u1", NOW - 3000, plain)
    val p =
        projectionWith {
          put("results", org.json.JSONArray().put(JSONObject().put("id", start.id).put("kind", "quickStart").put("outcome", "applied").put("saved", true)))
        }
    val absorbed = WristModel.absorbProjection(listOf(start), p, NOW)
    assertTrue(absorbed.single().caughtUp)
    // The phone's projection (stale for t2 here) is the truth now.
    assertEquals(1, ready(absorbed, projection = p).running.size)
  }

  @Test
  fun `a refused start comes off the screen and leaves a notice with its span`() {
    val plain = (ready().starts[1] as StartRow.Plain).recent
    val start = taps.start("u1", NOW - 7200_000, plain)
    val refused =
        WristModel.absorbDrain(
            listOf(start.copy(delivery = Delivery.QUEUED)),
            DrainReply(false, true, true, 0, 0, listOf(result(start.id, "refused", "changed", from = NOW - 7200_000))),
        )
    val s = ready(refused)
    assertEquals(1, s.running.size)
    val notice = s.notices.single()
    assertEquals("changed", notice.reason)
    assertEquals("Logo refresh", notice.title)
    assertEquals(NOW - 7200_000, notice.from)
    // No stop of it on the wrist: the span runs to now.
    assertEquals(NOW, notice.to)
    // Said once.
    assertTrue(ready(refused.map { it.copy(notified = true) }).notices.isEmpty())
  }

  @Test
  fun `a refused start's span ends at the wrist's own stop of it`() {
    val plain = (ready().starts[1] as StartRow.Plain).recent
    val start = taps.start("u1", NOW - 7200_000, plain)
    val started = ready(listOf(start)).running.first()
    val stop = taps.stop("u1", NOW - 600_000, started)
    val actions =
        WristModel.absorbDrain(listOf(start, stop), DrainReply(false, true, true, 0, 0, listOf(result(start.id, "refused", "missing"))))
    val notice = ready(actions).notices.single { it.commandId == start.id }
    assertEquals(NOW - 600_000, notice.to)
  }

  @Test
  fun `an unreadable batch is refused under the batch's own id`() {
    val s = ready()
    val stop = taps.stop("u1", NOW - 60_000, s.single!!)
    val stopped = ready(listOf(stop)).stopped!!
    val change = taps.changeEndTime("u1", NOW - 1000, stopped, stopped.items.single(), NOW - 1_800_000, TimerInfo("Homepage hero redesign"))
    assertTrue(change.id !in change.memberIds)
    val actions = WristModel.absorbDrain(listOf(stop, change), DrainReply(false, true, true, 0, 0, listOf(result(change.id, "refused", "unreadable"))))
    val after = ready(actions)
    // The refused batch shows nothing: the original stop stands.
    assertEquals(stop.id, after.stopped!!.actionId)
    assertTrue(after.notices.any { it.actionId == change.id && it.reason == "unreadable" })
  }

  @Test
  fun `a stop shows stopped at once, stamped, with Undo armed only from 800 ms`() {
    val s = ready()
    val stop = taps.stop("u1", NOW - 100, s.single!!)
    val after = ready(listOf(stop))
    assertTrue(after.running.isEmpty())
    val card = after.stopped!!
    assertEquals(NOW - 100, card.at)
    assertEquals(NOW - 100 + 800, card.undoArmedAt)
    assertEquals(Where.WAITING_FOR_PHONE, card.where)
    assertEquals(5399L, card.items.single().seconds)
    // Today keeps the stopped session (to its stop, 100 ms ago).
    assertEquals(3600L + 5399, after.todaySeconds)
    // 15 minutes on, the card goes.
    assertNull(ready(listOf(stop), now = NOW + 15 * 60_000).stopped)
  }

  @Test
  fun `Stopped at bills to the picked time`() {
    val s = ready()
    val stop = taps.stop("u1", NOW, s.single!!, stopAt = NOW - 1_800_000)
    assertEquals(3600L, ready(listOf(stop)).stopped!!.items.single().seconds)
  }

  @Test
  fun `Undo Stop runs the session again and the card goes`() {
    val s = ready()
    val stop = taps.stop("u1", NOW - 5000, s.single!!)
    val stopped = ready(listOf(stop)).stopped!!
    val undo = taps.undoStop("u1", NOW - 1000, stopped) { TimerInfo("Homepage hero redesign", workedSoFar = 7800, estimate = 10800) }
    val after = ready(listOf(stop) + undo)
    assertEquals(1791972000000L, after.single!!.runningSince)
    assertNull(after.stopped)
    // Today counts the session once, running, not also as done.
    assertEquals(3600L + 5400, after.todaySeconds)
  }

  @Test
  fun `Change end time is the stop card now`() {
    val s = ready()
    val stop = taps.stop("u1", NOW - 60_000, s.single!!)
    val stopped = ready(listOf(stop)).stopped!!
    val change = taps.changeEndTime("u1", NOW - 1000, stopped, stopped.items.single(), NOW - 1_800_000, TimerInfo("Homepage hero redesign"))
    val after = ready(listOf(stop, change))
    assertTrue(after.running.isEmpty())
    assertEquals(change.id, after.stopped!!.actionId)
    assertEquals(NOW - 1_800_000, after.stopped!!.items.single().stopAt)
  }

  @Test
  fun `a switch stops one and starts the other at the same moment, and a refused one writes nothing`() {
    val s = ready()
    val plain = (s.starts[1] as StartRow.Plain).recent
    val switch = taps.switch("u1", NOW, s.single!!, plain, switchAt = NOW - 300_000)
    val after = ready(listOf(switch))
    assertEquals("t2", after.single!!.taskId)
    assertEquals(NOW - 300_000, after.single!!.runningSince)
    val refused = WristModel.absorbDrain(listOf(switch), DrainReply(false, true, true, 0, 0, listOf(result(switch.id, "refused", "changed"))))
    assertEquals("t1", ready(refused).single!!.taskId)
  }

  @Test
  fun `Wrong task replaces the start and keeps its tap`() {
    val s = ready()
    val plain = (s.starts[1] as StartRow.Plain).recent
    val third = Fixtures.projection().timer!!.recent[0]
    val stopOld = taps.stop("u1", NOW - 10_000, s.single!!)
    val start = taps.start("u1", NOW - 6000, plain)
    val started = ready(listOf(stopOld, start)).running.first()
    val wrong = taps.wrongTask("u1", NOW - 2000, started, third)
    val after = ready(listOf(stopOld, start, wrong))
    assertEquals("t4", after.single!!.taskId)
    assertEquals(NOW - 6000, after.single!!.runningSince)
  }

  @Test
  fun `Keep going moves Still on it on`() {
    val asking = 1791993600000L + 1000
    val s = ready(now = asking)
    assertNotNull(s.stillOnIt(asking))
    val keep = taps.keepGoing("u1", asking, s.single!!)
    val after = ready(listOf(keep), now = asking + 1000)
    assertNull(after.stillOnIt(asking + 1000))
    assertEquals(asking + 21600_000, after.single!!.stillOnItAt)
  }

  @Test
  fun `Today restarts at midnight, the session keeps counting`() {
    val nextDay = NOW + 24 * 3600_000L
    val s = ready(now = nextDay)
    val midnight = java.time.LocalDate.of(2026, 10, 15).atStartOfDay(zone).toInstant().toEpochMilli()
    assertEquals((nextDay - midnight) / 1000, s.todaySeconds)
    assertEquals(5400 + 24 * 3600L, s.single!!.sessionSeconds(nextDay))
  }

  @Test
  fun `another user's taps are dropped, a signed-out phone keeps them for the same user`() {
    val s = ready()
    val stop = taps.stop("u1", NOW, s.single!!)
    val signedOut = Fixtures.projection("v1_watch_signed_out.json")
    assertEquals(1, WristModel.absorbProjection(listOf(stop), signedOut, NOW).size)
    val other = projectionWith { put("userId", "u2") }
    assertTrue(WristModel.absorbProjection(listOf(stop), other, NOW).isEmpty())
    // And another user's taps never show.
    assertEquals(1, ready(listOf(stop.copy(userId = "u2"))).running.size)
  }

  @Test
  fun `replies - wrongUser and notWritten wait, a refusal is final, a duplicate is queued`() {
    val stop = taps.stop("u1", NOW, ready().single!!).copy(delivery = Delivery.SENT)
    assertEquals(Delivery.UNSENT, WristModel.absorbReply(listOf(stop), Reply(stop.id, false, "wrongUser")).single().delivery)
    assertEquals(Delivery.UNSENT, WristModel.absorbReply(listOf(stop), Reply(stop.id, false, "notWritten")).single().delivery)
    val refused = WristModel.absorbReply(listOf(stop), Reply(stop.id, false, "expired")).single()
    assertEquals(Delivery.REFUSED, refused.delivery)
    assertEquals("expired", ready(listOf(refused)).notices.single().reason)
    assertEquals(Delivery.QUEUED, WristModel.absorbReply(listOf(stop), Reply(stop.id, true, null)).single().delivery)
    // A later refusal never undoes a queued one (two copies, one answer each).
    val queued = stop.copy(delivery = Delivery.QUEUED)
    assertEquals(Delivery.QUEUED, WristModel.absorbReply(listOf(queued), Reply(stop.id, false, "malformed")).single().delivery)
  }

  @Test
  fun `old taps are pruned`() {
    val stop = taps.stop("u1", NOW - WristModel.ACTION_MAX_AGE_MS - 1, ready().single!!)
    assertTrue(WristModel.prune(listOf(stop), base, NOW).isEmpty())
    val answered = taps.stop("u1", NOW - WristModel.ANSWERED_KEPT_MS - 1, ready().single!!).copy(caughtUp = true)
    assertTrue(WristModel.prune(listOf(answered), base, NOW).isEmpty())
  }

  @Test
  fun `seven days without the phone forget names and recents`() {
    val p = base.forgetNamesAndRecents()
    val s = ready(projection = p)
    assertFalse(s.names)
    assertEquals("", s.single!!.title)
    assertTrue(s.starts.isEmpty())
  }

  @Test
  fun `a stored action survives a round trip, and junk is skipped`() {
    val s = ready()
    val stop = taps.stop("u1", NOW, s.single!!).copy(results = mapOf("x" to result("x", "applied", saved = true)))
    assertEquals(stop, WristAction.fromJson(JSONObject(stop.toJson().toString())))
    assertNull(WristAction.fromJson(JSONObject("{}")))
    assertNull(WristAction.fromJson(JSONObject("""{"id": 5}""")))
  }

  @Test
  fun `the next change - Still on it, the end of Undo, midnight`() {
    val s = ready()
    // The booked job's answers run out first (the booking's end), then Still on it?.
    assertEquals(1791982800000L, NextChange.after(s, NOW, zone))
    assertEquals(1791993600000L, NextChange.after(s, 1791982800000L, zone))
    val stop = taps.stop("u1", NOW, s.single!!)
    val stopped = ready(listOf(stop))
    assertEquals(NOW + 800, NextChange.after(stopped, NOW, zone))
    assertEquals(NOW + StoppedView.UNDO_WINDOW_MS, NextChange.after(stopped, NOW + 1000, zone))
  }
}
