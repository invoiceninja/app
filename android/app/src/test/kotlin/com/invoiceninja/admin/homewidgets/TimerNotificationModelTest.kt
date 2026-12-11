package com.invoiceninja.admin.homewidgets

import java.io.File
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The timer notification's words and buttons (docs/timer-everywhere.md),
 * worked out from the snapshot's `timer` block and the notification's own
 * record of its taps — everything but the Android `Notification` itself.
 */
class TimerNotificationModelTest {
  private val minute = 60_000L
  private val hour = 60 * minute

  /** Midday, so "today" is the same day in any zone the test runs in. */
  private val midnight = 1_792_000_000_000L
  private val now = midnight + 12 * hour

  private val text =
      object : TimerNotificationModel.TimerText {
        override fun time(ms: Long) = "t${(ms - midnight) / minute}"

        override fun dateTime(ms: Long) = "d${(ms - midnight) / minute}"

        override fun duration(seconds: Long): String {
          val m = seconds / 60
          return if (m % 60 == 0L) "${m / 60}h" else "${m / 60}h ${m % 60}m"
        }

        override fun clock(seconds: Long) = HomeWidgets.elapsedText(seconds, java.util.Locale.ROOT)
      }

  private fun timer(
      task: String = "t1",
      company: String = "co1",
      since: Long = now - 30 * minute,
      worked: Long = 7200,
      estimate: Long? = 10_800,
      title: String = "Homepage hero redesign",
      canStop: Boolean = true,
      inForm: Boolean = false,
      stillOnItAt: Long? = since + 6 * hour,
  ) =
      JSONObject()
          .put("companyId", company)
          .put("taskId", task)
          .put("title", title)
          .put("client", "Bramble & Oak Coffee")
          .put("project", "Website")
          .put("runningSince", since)
          .put("workedSoFar", worked)
          .apply { estimate?.let { put("estimate", it) } }
          .put("canStop", canStop)
          .put("inForm", inForm)
          .apply { stillOnItAt?.let { put("stillOnItAt", it) } }

  private fun snapshot(
      vararg timers: JSONObject,
      names: Boolean = true,
      enabled: Boolean = true,
      signedIn: Boolean = true,
      writtenAt: Long = now - 5 * minute,
      todayStart: Long? = null,
      runningCount: Int = timers.size,
  ): WidgetSnapshot =
      WidgetSnapshot.parse(
          JSONObject()
              .put("v", 1)
              .put("writtenAt", writtenAt)
              .put("signedIn", signedIn)
              .put("userId", "u1")
              .put("activeCompanyId", "co1")
              .put(
                  "timer",
                  JSONObject()
                      .put("v", 1)
                      .put("enabled", enabled)
                      .put("names", names)
                      .put("stillOnItAfter", 21_600)
                      .put("day", "2026-10-14")
                      .put("todayDone", 3600)
                      .apply { todayStart?.let { put("todayStart", it) } }
                      .put("timers", JSONArray(timers.toList()))
                      .put("runningCount", runningCount),
              ),
      )

  private fun model(
      snapshot: WidgetSnapshot?,
      state: TimerNotificationState = TimerNotificationState(),
      pending: Set<String> = emptySet(),
      at: Long = now,
  ) = TimerNotificationModel(snapshot, state, pending, at, midnight, "2026-10-14", text)

  @Test
  fun oneTimerNamesTheTaskWithItsTaskAndTodayTotals() {
    val r = model(snapshot(timer(), todayStart = now - 90 * minute)).running()!!
    assertEquals("Homepage hero redesign", r.title)
    // 2h worked before this session, 30 minutes in it, against 3 hours.
    assertEquals("Task 2h 30m of 3h est. · Today 1h 30m", r.text)
    assertEquals("Bramble & Oak Coffee · Website", r.subText)
    assertEquals(now - 30 * minute, r.sessionStart)
    assertEquals(now - 30 * minute - 7_200_000, r.taskStart)
    assertEquals(9000L, r.workedSeconds)
    assertEquals(10_800L, r.estimateSeconds)
    assertEquals(now - 90 * minute, r.todayStart)
    assertEquals("Task · 3h est.", r.taskLabel)
    assertEquals("This session", r.sessionLabel)
    // The public version, on a Lock Screen that hides sensitive content.
    assertEquals("Timer running", r.publicTitle)
    assertEquals("Since t690", r.publicText)
    assertEquals(
        listOf("Stop", "Switch…"),
        r.actions.map {
          when (it) {
            is TimerNotificationModel.Action.Stop -> it.label
            is TimerNotificationModel.Action.Switch -> it.label
            else -> "?"
          }
        },
    )
    assertFalse(r.stillOnIt)
    assertFalse(r.hidden)
  }

  @Test
  fun underAppLockItNamesNothing() {
    val r = model(snapshot(timer(title = ""), names = false)).running()!!
    assertEquals("Timer running", r.title)
    assertTrue(r.text.startsWith("Since t690"))
    assertNull(r.subText)
  }

  @Test
  fun aTimerStartedYesterdaySaysSo() {
    val r = model(snapshot(timer(since = midnight - 2 * hour), names = false)).running()!!
    assertTrue(r.text, r.text.startsWith("Since yesterday t-120"))
  }

  @Test
  fun aStopStillQueuedHidesItsSession() {
    val s = snapshot(timer())
    assertNull(model(s, pending = setOf(WidgetStore.stopKey("t1", now - 30 * minute))).running())
  }

  @Test
  fun aStopTappedHereHidesItUntilTheAppHasWrittenAfterIt() {
    val t = TimerBlock.timer(timer())!!
    val stop =
        TimerNotificationState.StopRecord(
            id = "c1",
            timer = t,
            stoppedAt = now - minute,
            phase = TimerNotificationState.Phase.SYNCING,
        )
    val state = TimerNotificationState(stops = listOf(stop))
    // The snapshot predates the stop (a drain on a background launch writes none).
    assertNull(model(snapshot(timer(), writtenAt = now - 5 * minute), state).running())
    // Written after it and still listing the session: the stop didn't take.
    assertNotNull(model(snapshot(timer(), writtenAt = now), state).running())

    val stopped = model(snapshot(timer()), state).stopped()!!
    assertEquals("Stopped at t719", stopped.title)
    assertEquals("Homepage hero redesign 0:29:00 · Syncing…", stopped.text)
    assertTrue(stopped.syncing)
    assertNotNull(stopped.undo)
  }

  @Test
  fun theStoppedCardSaysWhereTheStopGotTo() {
    val t = TimerBlock.timer(timer())!!
    fun card(phase: TimerNotificationState.Phase, company: String = "co1", at: Long = now) =
        model(
                snapshot(),
                TimerNotificationState(
                    stops =
                        listOf(
                            TimerNotificationState.StopRecord(
                                "c1",
                                t.copy(companyId = company),
                                now - minute,
                                phase,
                            ),
                        ),
                ),
                at = at,
            )
            .stopped()
    assertEquals(
        "Homepage hero redesign 0:29:00",
        card(TimerNotificationState.Phase.SYNCED)!!.text,
    )
    assertEquals(
        "Homepage hero redesign 0:29:00 · Syncs when online",
        card(TimerNotificationState.Phase.OFFLINE)!!.text,
    )
    // Another company's: it goes when the app opens on it.
    assertEquals(
        "Stopped t719 · syncs when you open Invoice Ninja",
        card(TimerNotificationState.Phase.LATER, company = "co2")!!.title,
    )
    // Undo is offered for 15 minutes, and the card goes with it.
    assertNull(card(TimerNotificationState.Phase.SYNCED, at = now + 15 * minute))
    // Dropped by the app (changed on another device): it says so, never
    // "synced", and offers no Undo of a stop that didn't happen.
    val dropped = card(TimerNotificationState.Phase.NOT_APPLIED)!!
    assertEquals("Stop wasn't applied. Open Invoice Ninja to see the timer.", dropped.title)
    assertNull(dropped.undo)
  }

  @Test
  fun undoShowsTheTimerRunningAgainUntilTheSnapshotSays() {
    val t = TimerBlock.timer(timer())!!
    val state =
        TimerNotificationState(
            stops =
                listOf(
                    TimerNotificationState.StopRecord(
                        "c1",
                        t,
                        now - 2 * minute,
                        TimerNotificationState.Phase.SYNCED,
                        undoneAt = now - minute,
                    ),
                ),
        )
    // The app wrote the snapshot after the stop, without the timer.
    val r = model(snapshot(writtenAt = now - 90_000), state).running()!!
    assertEquals("t1", r.timers.single().taskId)
    assertNull(model(snapshot(writtenAt = now - 90_000), state).stopped())
    // Nothing written since, the stop still queued with its Undo: running.
    val pending = setOf(WidgetStore.stopKey("t1", now - 30 * minute))
    assertEquals(1, model(snapshot(timer(), writtenAt = now - 5 * minute), state, pending).running()!!.timers.size)
  }

  @Test
  fun twoTimersEachHaveAStopAndThereIsAStopAll() {
    val r =
        model(
                snapshot(
                    timer(task = "t1", title = "Reyes Studio", since = now - 84 * minute),
                    timer(task = "t9", company = "co2", title = "Harbor Co-op", since = now - 12 * minute),
                ),
            )
            .running()!!
    assertEquals("2 timers running", r.title)
    assertEquals(now - 12 * minute, r.sessionStart)
    assertEquals(listOf("Harbor Co-op · Since t708", "Reyes Studio · Since t636"), r.lines.take(2))
    assertEquals(
        listOf("Stop · Harbor Co-op", "Stop · Reyes Studio", "Stop all"),
        r.actions.map {
          when (it) {
            is TimerNotificationModel.Action.Stop -> it.label
            is TimerNotificationModel.Action.StopAll -> it.label
            else -> "?"
          }
        },
    )
    assertNull(r.taskStart)
    assertNull(r.todayStart)
  }

  @Test
  fun aTaskOpenInItsFormOffersOpenTaskNotStop() {
    val r = model(snapshot(timer(inForm = true))).running()!!
    assertTrue(r.actions.first() is TimerNotificationModel.Action.OpenTask)
    assertTrue(r.actions.none { it is TimerNotificationModel.Action.Stop })
  }

  @Test
  fun stillOnItAfterItsThresholdUntilKeepGoing() {
    val since = now - 7 * hour
    val s = snapshot(timer(since = since, stillOnItAt = since + 6 * hour))
    val r = model(s).running()!!
    assertTrue(r.stillOnIt)
    assertEquals("Still on it?", r.title)
    assertEquals(
        listOf("Stop now", "Keep going"),
        r.actions.map {
          when (it) {
            is TimerNotificationModel.Action.Stop -> it.label
            is TimerNotificationModel.Action.KeepGoing -> it.label
            else -> "?"
          }
        },
    )
    val kept =
        TimerNotificationState(keepGoing = mapOf("co1|t1|$since" to now - minute))
    val after = model(s, kept).running()!!
    assertFalse(after.stillOnIt)
    // Re-rendered by the ten-minute re-post well before it asks again.
    assertEquals(now + 10 * minute, after.nextChange)
    // Six hours after the Keep going, it asks again.
    assertTrue(model(s, kept, at = now + 6 * hour).running()!!.stillOnIt)
  }

  @Test
  fun aSwipeHidesItUntilTheRunningSetChanges() {
    val s = snapshot(timer())
    val signature = model(s).running()!!.signature
    assertTrue(model(s, TimerNotificationState(dismissed = signature)).running()!!.hidden)
    val another = snapshot(timer(), timer(task = "t2", since = now - minute))
    assertFalse(model(another, TimerNotificationState(dismissed = signature)).running()!!.hidden)
  }

  @Test
  fun nothingSignedOutDisabledOrTooNew() {
    assertNull(model(null).running())
    assertNull(model(snapshot(timer(), signedIn = false)).running())
    assertNull(model(snapshot(timer(), enabled = false)).running())
    val tooNew =
        WidgetSnapshot.parse(
            JSONObject()
                .put("v", 1)
                .put("signedIn", true)
                .put("timer", JSONObject().put("v", 2).put("enabled", true).put("timers", JSONArray().put(timer()))),
        )
    assertNull(model(tooNew).running())
  }

  @Test
  fun commandsAreTheShapesTheAppParses() {
    val t = TimerBlock.timer(timer())!!
    val stop = TimerActions.stopCommand("id1", "u1", t, now)
    assertEquals(
        setOf("v", "id", "kind", "userId", "at", "companyId", "taskId", "runningSince"),
        stop.keys().asSequence().toSet(),
    )
    assertEquals("stop", stop.getString("kind"))
    assertEquals(t.runningSince, stop.getLong("runningSince"))
    val record = TimerNotificationState.StopRecord("id1", t, now, TimerNotificationState.Phase.SYNCED)
    val undo = TimerActions.undoCommand("id2", "u1", record, now + minute)
    assertEquals("undoStop", undo.getString("kind"))
    assertEquals(now, undo.getLong("stoppedAt"))
    assertEquals(now + minute, undo.getLong("at"))
    assertEquals("keepGoing", TimerActions.keepGoingCommand("id3", "u1", t, now).getString("kind"))
  }

  @Test
  fun stateRoundTripsAndForgetsWhatIsSettled() {
    val t = TimerBlock.timer(timer())!!
    val state =
        TimerNotificationState(
            stops =
                listOf(
                    TimerNotificationState.StopRecord("a", t, now - 20 * minute, TimerNotificationState.Phase.SYNCED),
                    TimerNotificationState.StopRecord("b", t, now - minute, TimerNotificationState.Phase.OFFLINE, now),
                ),
            keepGoing = mapOf("co1|t1|1" to 5L),
            dismissed = "sig",
        )
    assertEquals(state, TimerNotificationState.parse(state.toJson()))
    // Past the Undo window and written after: gone.
    assertEquals(listOf("b"), state.pruned(now, snapshotWrittenAt = now - 10 * minute).stops.map { it.id })
    // Not written after: kept, so it still hides the session.
    assertEquals(2, state.pruned(now, snapshotWrittenAt = now - 30 * minute).stops.size)
  }

  @Test
  fun theGoldenTimerBlockDecodes() {
    val file = File("../../test/fixtures/home_widgets/v1_timer.json")
    val block = WidgetSnapshot.parse(JSONObject(file.readText())).timer!!
    assertEquals(1, block.version)
    assertTrue(block.live)
    assertTrue(block.names)
    assertEquals(21_600L, block.stillOnItAfterSeconds)
    assertEquals(2, block.runningCount)
    val first = block.timers.first()
    assertEquals("Homepage hero redesign", first.title)
    assertEquals(10_800L, first.estimate)
    assertTrue(first.canStop)
    val second = block.timers[1]
    assertNull(second.estimate)
    assertTrue(second.inForm)
    assertNull(second.stillOnItAt)
  }
}
