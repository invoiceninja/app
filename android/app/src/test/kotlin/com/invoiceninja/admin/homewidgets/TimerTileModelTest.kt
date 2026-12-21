package com.invoiceninja.admin.homewidgets

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The Quick Settings tile "Task timer" (docs/timer-everywhere.md § The Quick
 * Settings tile): what it says, unlocked and locked, and what a tap does,
 * from the snapshot's `timer` block and the taps recorded here.
 */
class TimerTileModelTest {
  private val minute = 60_000L
  private val hour = 60 * minute

  /** Midday, so "today" is the same day in any zone the test runs in. */
  private val midnight = 1_792_000_000_000L
  private val now = midnight + 12 * hour

  private val text =
      object : TimerNotificationModel.TimerText {
        override fun time(ms: Long) = "t${(ms - midnight) / minute}"

        override fun dateTime(ms: Long) = "d${(ms - midnight) / minute}"

        override fun duration(seconds: Long) = "${seconds / 60}m"

        override fun clock(seconds: Long) = HomeWidgets.elapsedText(seconds, java.util.Locale.ROOT)
      }

  private val words = TimerTileModel.Words(signIn = "Sign in", openApp = "Open Invoice Ninja", updateApp = "Update Invoice Ninja")

  private fun timer(
      task: String = "t1",
      company: String = "co1",
      since: Long = now - 30 * minute,
      title: String = "Homepage redesign",
      canStop: Boolean = true,
      inForm: Boolean = false,
  ) =
      JSONObject()
          .put("companyId", company)
          .put("taskId", task)
          .put("title", title)
          .put("runningSince", since)
          .put("workedSoFar", 600)
          .put("canStop", canStop)
          .put("inForm", inForm)

  private fun recent(
      task: String = "t2",
      company: String = "co1",
      title: String = "Logo refresh",
      quickStart: Boolean = true,
      validUntil: Long? = now + hour,
      siriUntil: Long? = null,
  ) =
      JSONObject()
          .put("companyId", company)
          .put("taskId", task)
          .put("title", title)
          .put("quickStart", quickStart)
          .apply { validUntil?.let { put("validUntil", it) } }
          .apply { siriUntil?.let { put("siriUntil", it) } }
          .put("worked", 5400)
          .put("estimate", 7200)

  private fun snapshot(
      timers: List<JSONObject> = emptyList(),
      recent: List<JSONObject> = emptyList(),
      names: Boolean = true,
      enabled: Boolean = false,
      tile: Boolean = true,
      signedIn: Boolean = true,
      appLock: Boolean = false,
      writtenAt: Long = now - 5 * minute,
      blockVersion: Int = 1,
      runningCount: Int = timers.size,
  ): WidgetSnapshot =
      WidgetSnapshot.parse(
          JSONObject()
              .put("v", 1)
              .put("writtenAt", writtenAt)
              .put("signedIn", signedIn)
              .put("userId", "u1")
              .put("appLock", appLock)
              .put("activeCompanyId", "co1")
              .put("strings", JSONObject().put("timer_resume_task", "Resume :task"))
              .put(
                  "timer",
                  JSONObject()
                      .put("v", blockVersion)
                      .put("enabled", enabled)
                      .apply { if (tile) put("tile", true) }
                      .put("names", names)
                      .put("stillOnItAfter", 21_600)
                      .put("day", "2026-10-14")
                      .put("timers", JSONArray(timers))
                      .put("runningCount", runningCount)
                      .put("recent", JSONArray(recent)),
              ),
      )

  private fun model(
      snapshot: WidgetSnapshot?,
      locked: Boolean = false,
      state: TimerNotificationState = TimerNotificationState(),
      pending: Set<String> = emptySet(),
      queued: Set<String> = emptySet(),
      at: Long = now,
  ) = TimerTileModel(snapshot, state, pending, queued, at, midnight, locked, text, words)

  private fun tile(snapshot: WidgetSnapshot?, locked: Boolean = false, state: TimerNotificationState = TimerNotificationState(), pending: Set<String> = emptySet(), queued: Set<String> = emptySet(), at: Long = now) =
      model(snapshot, locked, state, pending, queued, at).tile()

  private fun stop(timer: JSONObject, at: Long, undoneAt: Long? = null) =
      TimerNotificationState.StopRecord(
          id = "s-$at",
          timer = TimerBlock.timer(timer)!!,
          stoppedAt = at,
          phase = TimerNotificationState.Phase.SYNCING,
          undoneAt = undoneAt,
      )

  @Test
  fun runningUnlockedNamesTheTaskAndATapStopsIt() {
    val t = tile(snapshot(timers = listOf(timer())))
    assertTrue(t.active)
    assertEquals("Homepage redesign", t.subtitle)
    assertEquals(TimerTileModel.Says.STOPS, t.says)
    val tap = t.tap as TimerTileModel.Tap.Stop
    assertEquals(listOf("t1"), tap.timers.map { it.taskId })
  }

  /** Decision 1: names only while the phone is unlocked; decision 2: Stop needs no unlock. */
  @Test
  fun lockedItSaysOnlySinceAndStillStops() {
    val t = tile(snapshot(timers = listOf(timer())), locked = true)
    assertEquals("Since t690", t.subtitle)
    assertTrue(t.tap is TimerTileModel.Tap.Stop)
  }

  @Test
  fun underAppLockItNamesNothing() {
    assertEquals("Since t690", tile(snapshot(timers = listOf(timer(title = "")), names = false, appLock = true)).subtitle)
    // A block with names but App Lock on in the snapshot (an older writer) still names nothing.
    assertEquals("Since t690", tile(snapshot(timers = listOf(timer()), appLock = true)).subtitle)
  }

  @Test
  fun aSessionFromYesterdaySaysSo() {
    assertEquals("Since yesterday t-60", tile(snapshot(timers = listOf(timer(since = midnight - hour))), locked = true).subtitle)
  }

  @Test
  fun severalTimersSayTheCountAndStopEveryOneThatMayBeStopped() {
    val t =
        tile(
            snapshot(
                timers =
                    listOf(
                        timer(),
                        timer(task = "t9", company = "co2", since = now - hour),
                        timer(task = "t5", inForm = true, since = now - 2 * hour),
                        timer(task = "t6", canStop = false, since = now - 3 * hour),
                    ),
                runningCount = 5,
            ),
        )
    assertTrue(t.active)
    assertEquals("5 running", t.subtitle)
    // Another company's too: it waits for its company (the notification's rule).
    assertEquals(listOf("t1", "t9"), (t.tap as TimerTileModel.Tap.Stop).timers.map { it.taskId })
  }

  @Test
  fun aTimerOpenInItsFormOrNotTheUsersToStopOpensTheTask() {
    val inForm = tile(snapshot(timers = listOf(timer(inForm = true))))
    assertTrue(inForm.active)
    assertEquals("Open task", inForm.subtitle)
    assertEquals(TimerTileModel.Says.OPENS, inForm.says)
    assertEquals(TimerTileModel.Tap.Open("/tasks/t1", "co1"), inForm.tap)
    val notMine = tile(snapshot(timers = listOf(timer(canStop = false))))
    assertEquals(TimerTileModel.Tap.Open("/tasks/t1", "co1"), notMine.tap)
  }

  @Test
  fun nothingRunningResumesTheLastTaskWhenItIsAQuickStart() {
    val t = tile(snapshot(recent = listOf(recent())))
    assertFalse(t.active)
    assertEquals("Resume Logo refresh", t.subtitle)
    assertEquals(TimerTileModel.Says.RESUMES, t.says)
    assertEquals("t2", (t.tap as TimerTileModel.Tap.Resume).recent.taskId)
    // Locked: no name.
    assertEquals("Resume", tile(snapshot(recent = listOf(recent())), locked = true).subtitle)
  }

  /** A2: the snapshot is written only when the app runs, so its `siriUntil` (past midnight) wins. */
  @Test
  fun siriUntilOutlastsValidUntil() {
    val s = snapshot(recent = listOf(recent(validUntil = now - minute, siriUntil = now + 20 * hour)))
    assertTrue(tile(s).tap is TimerTileModel.Tap.Resume)
    // Without either, or past both: the app opens on the task to ask there.
    val past = tile(snapshot(recent = listOf(recent(validUntil = now - minute))))
    assertEquals("Choose task", past.subtitle)
    assertEquals(TimerTileModel.Says.OPENS, past.says)
    assertEquals(TimerTileModel.Tap.Open("/tasks/t2", "co1"), past.tap)
    // A booking (no quick start, no siriUntil).
    val booked = tile(snapshot(recent = listOf(recent(quickStart = false))))
    assertEquals(TimerTileModel.Tap.Open("/tasks/t2", "co1"), booked.tap)
  }

  @Test
  fun aQuickStartForAnotherCompanyIsNeverStartedHere() {
    val t = tile(snapshot(recent = listOf(recent(company = "co2"))))
    assertEquals(TimerTileModel.Tap.Open("/tasks/t2", "co2"), t.tap)
  }

  @Test
  fun noRecentTaskOpensTheTasksList() {
    val t = tile(snapshot())
    assertEquals("Choose task", t.subtitle)
    assertEquals(TimerTileModel.Tap.Open("/tasks", ""), t.tap)
    // A task still on a tmp_ id opens the list too.
    assertEquals(TimerTileModel.Tap.Open("/tasks", "co1"), tile(snapshot(recent = listOf(recent(task = "tmp_1", quickStart = false)))).tap)
  }

  @Test
  fun signedOutNoSnapshotTooNewOrNotFilledOpenTheApp() {
    fun check(t: TimerTileModel.Tile, subtitle: String) {
      assertFalse(t.active)
      assertEquals(subtitle, t.subtitle)
      assertEquals(TimerTileModel.Tap.OpenApp, t.tap)
      assertEquals(TimerTileModel.Says.OPENS, t.says)
    }
    check(tile(null), "Open Invoice Ninja")
    check(tile(snapshot(signedIn = false)), "Sign in")
    check(tile(snapshot(blockVersion = 2)), "Update Invoice Ninja")
    // Written before the tile was added, with the notification off: only pins.
    check(tile(snapshot(timers = listOf(timer()), tile = false)), "Open Invoice Ninja")
    // The notification on fills it for the tile too.
    assertTrue(tile(snapshot(timers = listOf(timer()), tile = false, enabled = true)).active)
  }

  @Test
  fun aTapJustAfterAStopIsIgnoredAndTheTileSaysStoppedForAMinute() {
    val s = snapshot(timers = listOf(timer()), recent = listOf(recent()))
    val state = TimerNotificationState(stops = listOf(stop(timer(), now)))
    val just = tile(s, state = state, at = now + 1_000)
    assertFalse(just.active)
    assertEquals("Stopped at t720", just.subtitle)
    assertEquals(TimerTileModel.Tap.Ignore, just.tap)
    // After two seconds a tap acts. The snapshot's recent list predates the
    // Stop (the task just stopped isn't in it), so it never resumes its first
    // task: it opens the task just stopped. Undo is the notification's.
    val later = tile(s, state = state, at = now + 3_000)
    assertEquals(TimerTileModel.Tap.Open("/tasks/t1", "co1"), later.tap)
    assertEquals(TimerTileModel.Says.OPENS, later.says)
    assertEquals("Stopped at t720", later.subtitle)
    assertEquals("Choose task", tile(s, state = state, at = now + 61_000).subtitle)
    // Once the app has written after it, the recent list is the truth again.
    val after = snapshot(recent = listOf(recent()), writtenAt = now + 10_000)
    assertEquals("Resume Logo refresh", tile(after, state = state, at = now + 61_000).subtitle)
  }

  @Test
  fun aStopQueuedElsewhereHidesTheSession() {
    val s = snapshot(timers = listOf(timer()), recent = listOf(recent()))
    val t = tile(s, pending = setOf(WidgetStore.stopKey("t1", now - 30 * minute)))
    assertFalse(t.active)
    assertTrue(t.tap is TimerTileModel.Tap.Resume)
  }

  private fun started(id: String = "q1", at: Long = now - minute, refused: Boolean = false) =
      TimerNotificationState.StartRecord(
          id = id,
          timer = TimerBlock.timer(timer(task = "t2", since = at, title = "Logo refresh"))!!,
          startedAt = at,
          refused = refused,
      )

  /** A4: a Resume shows running from the tap until a snapshot written after it says otherwise. */
  @Test
  fun aResumeTappedHereShowsRunningUntilTheAppHasWrittenAfterIt() {
    val state = TimerNotificationState(starts = listOf(started()))
    val before = snapshot(recent = listOf(recent()), writtenAt = now - 5 * minute)
    val shown = tile(before, state = state)
    assertTrue(shown.active)
    assertEquals("Logo refresh", shown.subtitle)
    assertEquals(listOf("t2"), (shown.tap as TimerTileModel.Tap.Stop).timers.map { it.taskId })
    // Written after it and no longer queued: the snapshot is the truth.
    val after = snapshot(recent = listOf(recent()), writtenAt = now - 30_000)
    assertFalse(tile(after, state = state).active)
    // Still queued (the app wrote before applying it): still shown.
    assertTrue(tile(after, state = state, queued = setOf("q1")).active)
    // Refused by the app: gone at once.
    assertFalse(tile(before, state = TimerNotificationState(starts = listOf(started(refused = true)))).active)
    // Stopped here since, by either session start: gone.
    val stopped = TimerNotificationState(starts = listOf(started()), stops = listOf(stop(timer(task = "t2", since = now - 2 * hour), now - 10_000)))
    assertFalse(tile(before, state = stopped).active)
  }

  /** An Undo of a Stop of a session the tile started: one timer, not two. */
  @Test
  fun anUndoneStopOfASessionStartedHereCountsOnce() {
    val start = started()
    val state =
        TimerNotificationState(
            starts = listOf(start),
            stops =
                listOf(
                    TimerNotificationState.StopRecord("s", start.timer, now - 30_000, TimerNotificationState.Phase.SYNCED, undoneAt = now - 20_000),
                ),
        )
    val t = tile(snapshot(recent = listOf(recent())), state = state)
    assertTrue(t.active)
    assertEquals("Logo refresh", t.subtitle)
    assertEquals(1, (t.tap as TimerTileModel.Tap.Stop).timers.size)
  }

  @Test
  fun theNotificationShowsAResumeTappedHereToo() {
    val state = TimerNotificationState(starts = listOf(started()))
    val s = snapshot(recent = listOf(recent()), enabled = true)
    val r = TimerNotificationModel(s, state, emptySet(), now, midnight, "2026-10-14", text, queued = emptySet()).running()!!
    assertEquals(1, r.count)
    assertEquals("Logo refresh", r.title)
    assertEquals(now - minute, r.sessionStart)
    assertNull(r.todayStart)
  }

  @Test
  fun theGoldenBlockCarriesRecentWithItsQuickValidity() {
    val block = WidgetSnapshot.parse(Fixtures.json("v1_timer.json")).timer!!
    assertEquals(listOf("t2", "t3"), block.recent.map { it.taskId })
    val first = block.recent[0]
    assertEquals("Logo refresh", first.title)
    assertEquals(first.siriUntil, first.quickUntil)
    assertEquals(5400L, first.worked)
    assertEquals(7200L, first.estimate)
    assertNull(block.recent[1].quickUntil)
    assertTrue(block.filled)
  }
}
