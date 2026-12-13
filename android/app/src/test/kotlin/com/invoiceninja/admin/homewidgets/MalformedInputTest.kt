package com.invoiceninja.admin.homewidgets

import java.util.Locale
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The widgets and the timer notification read files the app wrote, from a
 * process the app can't restart: whatever a file holds, the decoders answer,
 * and what they answer can be laid out and worded without an exception
 * (docs/native-tests.md). Plain JVM; the drawing is in WidgetRenderTest.
 */
class MalformedInputTest {
  private val minute = 60_000L
  private val midnight = 1_792_000_000_000L
  private val now = midnight + 12 * 60 * minute

  private val text =
      object : TimerNotificationModel.TimerText {
        override fun time(ms: Long) = "t$ms"

        override fun dateTime(ms: Long) = "d$ms"

        override fun duration(seconds: Long) = "${seconds}s"

        override fun clock(seconds: Long) = HomeWidgets.elapsedText(seconds, Locale.ROOT)
      }

  /** Decodes [json] every way the widgets and the notification do, and uses the result. */
  private fun exercise(json: String) {
    val parsed = runCatching { JSONObject(json) }.getOrNull() ?: return
    val s = WidgetSnapshot.parse(parsed)
    for (c in s.companies) {
      for (t in c.timers) {
        HomeWidgets.elapsedText((now - t.runningSince) / 1000 + t.priorSeconds)
        HomeWidgets.taskRoute(t.taskId)
        WidgetStore.stopKey(t.taskId, t.runningSince)
      }
      c.today?.let { HomeWidgets.hoursMinutes(it.doneSeconds) }
      c.figures?.outstanding?.pastDueShare?.let { SnapshotWidgetProvider.barProgress(it) }
      for (p in c.figures?.periods?.values ?: emptyList()) HomeWidgets.periodEnded(p.endsOn)
      for (r in (c.figures?.attention?.pastDue ?: emptyList()) + (c.figures?.attention?.dueSoon ?: emptyList())) {
        HomeWidgets.parseDate(r.lateSince)
        HomeWidgets.parseDate(r.dueOn)
      }
      TimerWidgetProvider.plan(
          c.timers.map { floatArrayOf(60f, 50f, 40f) }, c.runningCount, 4f, 16f, 120f)
      AttentionWidgetProvider.plan(
          AttentionWidgetProvider.Heights(18f, 14f, 48f, 22f, 70f),
          roomDp = 200f,
          tightDp = 230f,
          lateCount = c.figures?.attention?.pastDue?.size ?: 0,
          soonCount = c.figures?.attention?.dueSoon?.size ?: 0,
          hasNextDue = c.figures?.attention?.nextDue != null,
          hasOutstanding = c.figures?.outstanding != null,
      )
    }
    s.string("stop", "Stop")
    s.company("")
    val block = s.timer
    val stopping = block?.timers?.take(1)?.map { WidgetStore.stopKey(it.taskId, it.runningSince) }?.toSet()
    val state =
        TimerNotificationState(
            stops =
                block?.timers?.map {
                  TimerNotificationState.StopRecord("s-${it.taskId}", it, now - minute, TimerNotificationState.Phase.SYNCING)
                } ?: emptyList())
    for (pending in listOf(emptySet(), stopping ?: emptySet())) {
      for (st in listOf(TimerNotificationState(), state)) {
        for (at in listOf(now, now + 30 * 24 * 60 * minute, 0L, Long.MAX_VALUE / 2)) {
          val model = TimerNotificationModel(s, st, pending, at, midnight, "2026-10-14", text)
          model.running()?.let { r ->
            r.title
            r.text
            r.actions
            r.nextChange
          }
          model.stopped()
        }
      }
      TimerNotificationState.parse(state.toJson()).pruned(now, s.writtenAt)
    }
  }

  @Test
  fun everyMutationOfEveryFixtureDecodesAndIsUsable() {
    var count = 0
    for (name in Fixtures.names) {
      for (json in Fixtures.everyMutation(Fixtures.json(name))) {
        count++
        exercise(json)
      }
    }
    assertTrue("swept $count", count > 1000)
  }

  @Test
  fun extremeNumbersEverywhere() {
    val keys =
        setOf(
            "runningSince", "writtenAt", "fetchedAt", "todayStart", "stillOnItAt", "validUntil", "v",
            "priorSeconds", "workedSoFar", "estimate", "todayDone", "doneSeconds", "runningCount",
            "unpaidCount", "pastDueCount", "deltaPct", "stillOnItAfter", "pastDueShare")
    val extremes: List<Any> =
        listOf(1e300, -1e300, 1e19, -1e19, Long.MAX_VALUE, Long.MIN_VALUE, -1, 0, 0.4, 8.64e15, 4_294_967_297L)
    for (name in Fixtures.names) {
      for (value in extremes) {
        exercise(Fixtures.replacingAll(Fixtures.json(name), keys, value).toString())
        for (key in keys) exercise(Fixtures.replacingAll(Fixtures.json(name), setOf(key), value).toString())
      }
    }
  }

  @Test
  fun hugeInputs() {
    // Ten thousand timers, the first with a megabyte name.
    fun timer(title: String) =
        JSONObject()
            .put("companyId", "co1")
            .put("taskId", "t1")
            .put("title", title)
            .put("runningSince", now - minute)
            .put("canStop", true)
    val json = Fixtures.json("v1_timer.json")
    val block = json.getJSONObject("timer")
    block.put("timers", JSONArray(List(10_000) { if (it == 0) timer("🥷".repeat(250_000)) else timer("Task") }))
    json.put("timer", block)
    exercise(json.toString())
    assertEquals(10_000, WidgetSnapshot.parse(json).timer!!.runningCount)
  }

  @Test
  fun aHugeVersionIsNewerNeverWrappedToAnOldOne() {
    for (v in listOf<Any>(2, 1e300, Long.MAX_VALUE, 4_294_967_297L)) {
      val s = WidgetSnapshot.parse(JSONObject().put("v", v).put("timer", JSONObject().put("v", v)))
      assertTrue("snapshot v=$v", s.tooNew)
      assertTrue("timer v=$v", s.timer!!.tooNew)
    }
    assertFalse(WidgetSnapshot.parse(JSONObject().put("v", 1)).tooNew)
    assertFalse(WidgetSnapshot.parse(JSONObject().put("v", "x")).tooNew)
  }

  @Test
  fun aWidgetTimerWithNoUsableStartIsNotShown() {
    for (since in listOf<Any>(0, -1, -1e300, 1e300, Long.MAX_VALUE, Long.MIN_VALUE, "soon", JSONObject.NULL)) {
      val s =
          WidgetSnapshot.parse(
              JSONObject()
                  .put("v", 1)
                  .put("activeCompanyId", "c")
                  .put(
                      "companies",
                      JSONArray()
                          .put(
                              JSONObject()
                                  .put("id", "c")
                                  .put("timers", JSONArray().put(JSONObject().put("taskId", "t").put("runningSince", since))))))
      assertEquals("runningSince $since: not running since 1970", 0, s.company("")!!.timers.size)
      assertNull(
          "timer block, runningSince $since",
          TimerBlock.timer(JSONObject().put("companyId", "c").put("taskId", "t").put("runningSince", since)))
    }
  }

  @Test
  fun countsAreBoundedSoSumsCantWrap() {
    val block =
        TimerBlock.parse(
            JSONObject()
                .put("v", 1)
                .put("todayDone", 1e300)
                .put(
                    "timers",
                    JSONArray()
                        .put(
                            JSONObject()
                                .put("companyId", "c")
                                .put("taskId", "t")
                                .put("runningSince", now)
                                .put("workedSoFar", Long.MAX_VALUE)
                                .put("estimate", 1e300))))!!
    val timer = block.timers.single()
    assertTrue("todayDone ${block.todayDone}", block.todayDone in 0..9_007_199_254_740_992L)
    assertTrue(timer.workedSoFar + block.todayDone > 0)
    assertTrue((timer.estimate ?: 0) > 0)
  }
}
