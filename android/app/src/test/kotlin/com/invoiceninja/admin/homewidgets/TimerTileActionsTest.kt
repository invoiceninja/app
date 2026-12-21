package com.invoiceninja.admin.homewidgets

import android.app.Application
import android.content.Context
import androidx.test.core.app.ApplicationProvider
import java.io.File
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/**
 * What a Quick Settings tile tap writes (docs/timer-everywhere.md § The Quick
 * Settings tile): a Resume is the existing `quickStart` with `source: "tile"`
 * and a record that shows it running from the tap; a drain's reply moves it
 * to where the app started it, or drops it; the tile's presence is what
 * fills the block (`installed`).
 */
@RunWith(RobolectricTestRunner::class)
@Config(application = Application::class, sdk = [35])
class TimerTileActionsTest {
  private val context: Context = ApplicationProvider.getApplicationContext()

  @Before
  fun clean() {
    File(context.noBackupFilesDir, "home_widgets").deleteRecursively()
  }

  /** The golden timer snapshot, with its two timers stopped: the tile offers Resume. */
  private fun writeIdle(writtenAt: Long = 1_000L) {
    val json = Fixtures.json("v1_timer.json")
    json.put("writtenAt", writtenAt)
    json.getJSONObject("timer").put("timers", org.json.JSONArray()).put("runningCount", 0)
    WidgetStore.writeSnapshot(context, json.toString())
  }

  private fun recent(): TimerBlock.Recent = WidgetStore.readSnapshot(context)!!.timer!!.recent.first()

  @Test
  fun aResumeQueuesTheTilesQuickStartAndShowsItRunningFromTheTap() {
    writeIdle()
    val at = 1_791_990_000_000L
    assertTrue(TimerActions.quickStart(context, recent(), at))
    val queued = WidgetStore.commands(context).map { JSONObject(it["json"]!!) }
    assertEquals(1, queued.size)
    val c = queued.single()
    assertEquals("quickStart", c.getString("kind"))
    assertEquals("tile", c.getString("source"))
    assertEquals("u1", c.getString("userId"))
    assertEquals("co1", c.getString("companyId"))
    assertEquals("t2", c.getString("taskId"))
    assertEquals(at, c.getLong("at"))
    assertFalse(c.has("pin"))

    val start = WidgetStore.readTimerState(context).starts.single()
    assertEquals(c.getString("id"), start.id)
    assertEquals(at, start.timer.runningSince)
    assertEquals(5400L, start.timer.workedSoFar)
    assertEquals(7200L, start.timer.estimate)
    assertTrue(start.timer.canStop)
    // Still on it? from the tap, by the block's threshold.
    assertEquals(at + 21_600_000L, start.timer.stillOnItAt)
    assertEquals(setOf(c.getString("id")), WidgetStore.queuedIds(context))

    // The tile now shows it running, and a tap would stop that session.
    val tile = TimerTile.model(context, locked = false, now = at + 60_000).tile()
    assertTrue(tile.active)
    assertEquals(listOf(at), (tile.tap as TimerTileModel.Tap.Stop).timers.map { it.runningSince })
  }

  @Test
  fun signedOutNothingIsQueued() {
    WidgetStore.writeSnapshot(context, Fixtures.text("v1_signed_out.json"))
    val r = TimerBlock.Recent("co1", "t2", "", "", "", true, null, null, null, null)
    assertFalse(TimerActions.quickStart(context, r, 1L))
    assertTrue(WidgetStore.commands(context).isEmpty())
    assertTrue(WidgetStore.readTimerState(context).starts.isEmpty())
  }

  @Test
  fun aDrainsReplyMovesAResumedStartToWhereItBeganOrDropsARefusedOne() {
    writeIdle()
    val at = 1_791_990_000_000L
    TimerActions.quickStart(context, recent(), at)
    val id = WidgetStore.readTimerState(context).starts.single().id
    // Resumed a rounded entry that ran 10:00 to 10:20: it runs from 10:00,
    // and those 20 minutes, in `worked` already, aren't counted twice.
    val began = at - 40 * 60_000L
    val prior = began + 20 * 60_000L
    TimerActions.startsAnswered(
        context,
        listOf(mapOf("id" to id, "outcome" to "applied", "runningSince" to began, "priorStop" to prior), mapOf("id" to "other")),
    )
    val moved = WidgetStore.readTimerState(context).starts.single()
    assertEquals(began, moved.timer.runningSince)
    assertEquals(5400L - 20 * 60, moved.timer.workedSoFar)
    assertEquals(began + 21_600_000L, moved.timer.stillOnItAt)
    assertFalse(moved.refused)

    TimerActions.startsAnswered(context, listOf(mapOf("id" to id, "outcome" to "refused")))
    assertTrue(WidgetStore.readTimerState(context).starts.single().refused)
    assertFalse(TimerTile.model(context, locked = false, now = at + 60_000).tile().active)
  }

  @Test
  fun theStateKeepsItsStartsAcrossAWriteAndPrunesSettledOnes() {
    writeIdle()
    val at = 1_791_990_000_000L
    TimerActions.quickStart(context, recent(), at)
    val state = WidgetStore.readTimerState(context)
    assertEquals(state, TimerNotificationState.parse(state.toJson()))
    // The app wrote after it, past the Undo window: gone.
    assertTrue(state.pruned(now = at + 16 * 60_000, snapshotWrittenAt = at + 1).starts.isEmpty())
    // Not written after it yet: kept.
    assertEquals(1, state.pruned(now = at + 16 * 60_000, snapshotWrittenAt = at - 1).starts.size)
  }

  @Test
  fun theTilesPresenceIsReportedForTheAppToFillTheBlock() {
    assertEquals(false, HomeWidgets.installed(context)["tile"])
    assertTrue(WidgetStore.setTileAdded(context, true))
    assertFalse(WidgetStore.setTileAdded(context, true))
    assertEquals(true, HomeWidgets.installed(context)["tile"])
    assertTrue(WidgetStore.setTileAdded(context, false))
    assertEquals(false, HomeWidgets.installed(context)["tile"])
  }

  @Test
  fun withNoSnapshotTheTileSaysOpenInTheDevicesLanguage() {
    val tile = TimerTile.model(context, locked = true).tile()
    assertEquals("Open Invoice Ninja", tile.subtitle)
    assertEquals(TimerTileModel.Tap.OpenApp, tile.tap)
  }

  /** The tile's fallback job: Stops left for the app's next run are marked as the drain went. */
  @Test
  fun aJobsDrainSettlesTheStopsLeftForLater() {
    WidgetStore.writeSnapshot(context, Fixtures.text("v1_timer.json"))
    val block = WidgetStore.readSnapshot(context)!!.timer!!
    TimerActions.stop(context, block.timers, 1_791_990_000_000L)
    TimerActions.settle(context, TimerNotificationState.Phase.LATER)
    val ids = WidgetStore.readTimerState(context).stops.associate { it.timer.companyId to it.id }
    TimerActions.laterAnswered(context, mapOf("signedIn" to true, "synced" to true, "notApplied" to emptyList<String>()))
    val phases = WidgetStore.readTimerState(context).stops.associate { it.timer.companyId to it.phase }
    // The active company's went; another company's waits for its company.
    assertEquals(TimerNotificationState.Phase.SYNCED, phases["co1"])
    assertEquals(TimerNotificationState.Phase.LATER, phases["co2"])
    TimerActions.settle(context, TimerNotificationState.Phase.LATER)
    val state = WidgetStore.readTimerState(context)
    WidgetStore.writeTimerState(context, state.copy(stops = state.stops.map { it.copy(phase = TimerNotificationState.Phase.LATER) }))
    TimerActions.laterAnswered(context, mapOf("signedIn" to true, "synced" to false, "notApplied" to listOf(ids["co1"])))
    assertEquals(
        TimerNotificationState.Phase.NOT_APPLIED,
        WidgetStore.readTimerState(context).stops.first { it.timer.companyId == "co1" }.phase,
    )
  }
}
