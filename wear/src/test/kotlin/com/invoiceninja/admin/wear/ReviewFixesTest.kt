package com.invoiceninja.admin.wear

import android.app.NotificationManager
import android.content.Context
import androidx.test.core.app.ApplicationProvider
import com.invoiceninja.admin.wear.Fixtures.NOW
import com.invoiceninja.admin.wear.contract.Decoded
import com.invoiceninja.admin.wear.contract.Projection
import com.invoiceninja.admin.wear.contract.ProjectionCodec
import com.invoiceninja.admin.wear.data.WristStore
import com.invoiceninja.admin.wear.model.Delivery
import com.invoiceninja.admin.wear.model.PhoneStatus
import com.invoiceninja.admin.wear.model.StartRow
import com.invoiceninja.admin.wear.model.WristAction
import com.invoiceninja.admin.wear.model.WristModel
import com.invoiceninja.admin.wear.model.WristState
import com.invoiceninja.admin.wear.model.WristTaps
import com.invoiceninja.admin.wear.notify.WristNotifier
import com.invoiceninja.admin.wear.tile.TileClicks
import java.time.ZoneId
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceUntilIdle
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

/** The independent review's findings, each pinned (docs/watch-apps.md § The Wear OS app). */
@OptIn(ExperimentalCoroutinesApi::class)
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class ReviewFixesTest {
  private val zone = ZoneId.of("UTC")
  private val taps = WristTaps()
  private val context = ApplicationProvider.getApplicationContext<Context>()

  private class CountingLink : Link {
    var sends = 0

    override suspend fun send(action: WristAction): Boolean {
      sends++
      return true
    }

    override suspend fun look() {}

    override suspend fun phoneStatus() = PhoneStatus.PRESENT

    override suspend fun latestState(): String? = null

    override suspend fun forget(ids: List<String>) {}
  }

  private val link = CountingLink()
  private val scope = TestScope(StandardTestDispatcher())
  private var now = NOW
  private lateinit var wrist: Wrist

  @Before
  fun setUp() {
    context.getSharedPreferences(WristStore.FILE, 0).edit().clear().commit()
    wrist = Wrist(context, WristStore(context), link, { _, _, _ -> }, { now }, scope)
  }

  private fun projection(edit: JSONObject.() -> Unit = {}): Projection =
      (ProjectionCodec.decode(JSONObject(Fixtures.text("v1_watch.json")).apply(edit).toString()) as Decoded.Ok).projection

  private fun result(id: String, outcome: String, extra: JSONObject.() -> Unit = {}) =
      JSONObject().put("id", id).put("kind", "stop").put("outcome", outcome).put("companyId", "co1").put("taskId", "t1").apply(extra)

  private fun ready(p: Projection, actions: List<WristAction>, at: Long = NOW) =
      WristModel.reduce(p, false, PhoneStatus.PRESENT, actions, at, zone) as WristState.Ready

  // 1. A `waiting` result (another company's stop, applied once it is active)
  // isn't in the projection: the timer stays stopped on the wrist.
  @Test
  fun waitingIsNotCaughtUp() {
    val s = ready(projection(), emptyList())
    val stop = taps.stop("u1", NOW - 1000, s.single!!)
    val p = projection { put("results", JSONArray().put(result(stop.id, "waiting"))) }
    val absorbed = WristModel.absorbProjection(listOf(stop), p, NOW)
    assertFalse(absorbed.single().caughtUp)
    assertTrue(ready(p, absorbed).running.isEmpty())
  }

  // 2. A refusal the watch retries later is never resent from the reply.
  @Test
  fun wrongUserDoesNotLoop() {
    wrist.onProjection(Fixtures.text("v1_watch.json"))
    val s = wrist.state() as WristState.Ready
    val stop = taps.stop("u1", now, s.single!!)
    wrist.tap(stop)
    scope.advanceUntilIdle()
    assertEquals(1, link.sends)
    repeat(5) {
      wrist.onReply("""{"v":1,"id":"${stop.id}","status":"refused","reason":"wrongUser"}""")
      scope.advanceUntilIdle()
    }
    assertEquals(1, link.sends)
    assertEquals(Delivery.UNSENT, wrist.store.actions.single().delivery)
    // It goes again with the next projection.
    wrist.onProjection(Fixtures.text("v1_watch.json"))
    scope.advanceUntilIdle()
    assertEquals(2, link.sends)
  }

  // 3. Cancel / Wrong task? stay for their window after the phone answers.
  @Test
  fun wristStartOutlivesTheAnswer() {
    val s = ready(projection(), emptyList())
    val stop = taps.stop("u1", NOW - 5000, s.single!!)
    val start = taps.start("u1", NOW - 3000, (s.starts[1] as StartRow.Plain).recent)
    val p = projection {
      val timer = getJSONObject("timer")
      timer.put(
          "timers",
          JSONArray().put(
              JSONObject().put("companyId", "co1").put("taskId", "t2").put("title", "Logo refresh").put("runningSince", NOW - 3000),
          ),
      )
      put(
          "results",
          JSONArray()
              .put(result(stop.id, "applied"))
              .put(result(start.id, "applied") { put("kind", "quickStart").put("taskId", "t2").put("runningSince", NOW - 3000) }),
      )
    }
    val absorbed = WristModel.absorbProjection(listOf(stop, start), p, NOW)
    assertTrue(absorbed.all { it.caughtUp })
    assertNotNull(ready(p, absorbed).single!!.wristStart)
    // Past the window, it goes.
    assertEquals(null, ready(p, absorbed, NOW - 3000 + 31_000).single!!.wristStart)
  }

  // 4. The tile's Cancel only inside the first seconds.
  @Test
  fun tileCancelHasAWindow() {
    wrist.onProjection(Fixtures.text("v1_watch.json"))
    val s = wrist.state() as WristState.Ready
    wrist.tap(taps.stop("u1", now - 60_000, s.single!!))
    val startAt = now - 20_000
    wrist.tap(taps.start("u1", startAt, (s.starts[1] as StartRow.Plain).recent))
    assertFalse(TileClicks.handle(wrist, "cancel|co1|t2|$startAt|r1", now))
    assertFalse(wrist.store.actions.any { it.kind == "cancelStart" })
  }

  // 5. With notifications off, a notice isn't marked seen: the app shows it.
  @Test
  fun deniedNotificationsKeepTheNotice() {
    shadowOf(context.getSystemService(NotificationManager::class.java)).setNotificationsEnabled(false)
    wrist.onProjection(Fixtures.text("v1_watch.json"))
    val s = wrist.state() as WristState.Ready
    val start = taps.start("u1", now - 60_000, (s.starts[1] as StartRow.Plain).recent)
    wrist.tap(start)
    wrist.onDrain("""{"v":1,"kind":"drain","signedIn":true,"results":[{"id":"${start.id}","kind":"quickStart","outcome":"refused","reason":"changed","companyId":"co1","taskId":"t2"}]}""")
    WristNotifier.update(wrist, wrist.state(), now)
    assertFalse(wrist.store.actions.single { it.id == start.id }.notified)
    assertEquals(1, (wrist.state() as WristState.Ready).notices.size)
  }

  // 7. A tap the phone's projection already shows isn't "waiting for phone".
  @Test
  fun caughtUpTapsAreNotWaiting() {
    val s = ready(projection(), emptyList())
    val stop = taps.stop("u1", NOW - 1000, s.single!!).copy(delivery = Delivery.SENT, caughtUp = true)
    assertEquals(0, ready(projection(), listOf(stop)).waiting)
  }

  // 9. Names go from storage after seven days; a refused switch is one notice;
  // a replayed tile click is never sent twice.
  @Test
  fun forgottenNamesLeaveStorage() {
    wrist.onProjection(Fixtures.text("v1_watch.json"))
    now += 8 * 24 * 3600_000L
    wrist.state()
    assertFalse(JSONObject(wrist.store.projection!!).getBoolean("names"))
    assertFalse(wrist.store.projection!!.contains("Homepage hero redesign"))
  }

  @Test
  fun refusedSwitchIsOneNotice() {
    val s = ready(projection(), emptyList())
    val switch = taps.switch("u1", NOW - 60_000, s.single!!, (s.starts[1] as StartRow.Plain).recent)
    val refused =
        WristModel.absorbDrain(
            listOf(switch),
            ProjectionCodec.decodeDrain(
                """{"v":1,"kind":"drain","results":[{"id":"${switch.id}","kind":"switch","outcome":"refused","reason":"changed","companyId":"co1","taskId":"t2"}]}""",
            )!!,
        )
    val notices = ready(projection(), refused).notices
    assertEquals(1, notices.size)
    assertEquals("Logo refresh", notices.single().title)
  }

  @Test
  fun replayedTileClickIsNotResent() {
    wrist.onProjection(Fixtures.text("v1_watch.json"))
    val id = "keep|co1|t1|1791972000000|r1"
    assertTrue(TileClicks.handle(wrist, id, now))
    assertFalse(TileClicks.handle(wrist, id, now + 5000))
    assertEquals(1, wrist.store.actions.count { it.kind == "keepGoing" })
  }
}
