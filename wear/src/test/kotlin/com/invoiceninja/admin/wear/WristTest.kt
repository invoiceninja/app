package com.invoiceninja.admin.wear

import androidx.test.core.app.ApplicationProvider
import com.invoiceninja.admin.wear.Fixtures.NOW
import com.invoiceninja.admin.wear.data.WristStore
import com.invoiceninja.admin.wear.model.Delivery
import com.invoiceninja.admin.wear.model.PhoneStatus
import com.invoiceninja.admin.wear.model.StartRow
import com.invoiceninja.admin.wear.model.WristAction
import com.invoiceninja.admin.wear.model.WristState
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceUntilIdle
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/** The coordinator with a fake Data Layer: what is sent, when, and what is never sent. */
@OptIn(ExperimentalCoroutinesApi::class)
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class WristTest {
  private class FakeLink : Link {
    val sent = mutableListOf<WristAction>()
    val forgotten = mutableListOf<String>()
    var looks = 0
    var up = true
    var latest: String? = null

    override suspend fun send(action: WristAction): Boolean = up.also { if (it) sent += action }

    override suspend fun look() {
      looks++
    }

    override suspend fun phoneStatus() = PhoneStatus.PRESENT

    override suspend fun latestState(): String? = latest

    override suspend fun forget(ids: List<String>) {
      forgotten += ids
    }
  }

  private val context = ApplicationProvider.getApplicationContext<android.content.Context>()
  private val link = FakeLink()
  private val scope = TestScope(StandardTestDispatcher())
  private var now = NOW
  private lateinit var wrist: Wrist

  @Before
  fun setUp() {
    context.getSharedPreferences(WristStore.FILE, 0).edit().clear().commit()
    wrist = Wrist(context, WristStore(context), link, { _, _, _ -> }, { now }, scope)
  }

  private fun ready() = wrist.state() as WristState.Ready

  @Test
  fun `a projection arrives, a tap is sent once, in tap order`() {
    wrist.onProjection(Fixtures.text("v1_watch.json"))
    val s = ready()
    val stop = wrist.taps.stop(s.userId, now, s.single!!)
    wrist.tap(stop)
    now += 1000
    val plain = (s.starts[1] as StartRow.Plain).recent
    val start = wrist.taps.start(s.userId, now, plain)
    wrist.tap(start)
    scope.advanceUntilIdle()
    assertEquals(listOf(stop.id, start.id), link.sent.map { it.id })
    assertTrue(wrist.store.actions.all { it.delivery == Delivery.SENT })
    // The relay's verdict.
    wrist.onReply("""{"v":1,"id":"${stop.id}","status":"queued"}""")
    assertEquals(Delivery.QUEUED, wrist.store.actions.first { it.id == stop.id }.delivery)
  }

  @Test
  fun `offline, taps wait in order and go when the phone is back`() {
    wrist.onProjection(Fixtures.text("v1_watch.json"))
    link.up = false
    val s = ready()
    wrist.tap(wrist.taps.stop(s.userId, now, s.single!!))
    scope.advanceUntilIdle()
    assertTrue(link.sent.isEmpty())
    assertEquals(1, ready().waiting)
    link.up = true
    wrist.onPhone(PhoneStatus.PRESENT)
    scope.advanceUntilIdle()
    assertEquals(1, link.sent.size)
  }

  @Test
  fun `signed out, nothing is sent and the taps are kept for the same user`() {
    wrist.onProjection(Fixtures.text("v1_watch.json"))
    val s = ready()
    link.up = false
    wrist.tap(wrist.taps.stop(s.userId, now, s.single!!))
    scope.advanceUntilIdle()
    link.up = true
    wrist.onProjection(Fixtures.text("v1_watch_signed_out.json"))
    scope.advanceUntilIdle()
    assertEquals(WristState.SignedOut, wrist.state())
    assertTrue(link.sent.isEmpty())
    assertEquals(1, wrist.store.actions.size)
    // Back as the same user: sent.
    wrist.onProjection(Fixtures.text("v1_watch.json"))
    scope.advanceUntilIdle()
    assertEquals(1, link.sent.size)
  }

  @Test
  fun `another user's taps are dropped and their queued copies taken back`() {
    wrist.onProjection(Fixtures.text("v1_watch.json"))
    val s = ready()
    link.up = false
    val stop = wrist.taps.stop(s.userId, now, s.single!!)
    wrist.tap(stop)
    scope.advanceUntilIdle()
    val other = JSONObject(Fixtures.text("v1_watch.json")).put("userId", "u2").put("writtenAt", NOW + 1)
    wrist.onProjection(other.toString())
    scope.advanceUntilIdle()
    assertTrue(wrist.store.actions.isEmpty())
    assertEquals(listOf(stop.id), link.forgotten)
  }

  @Test
  fun `junk from the phone changes nothing and never throws`() {
    wrist.onProjection(Fixtures.text("v1_watch.json"))
    val before = wrist.store.projection
    for (junk in listOf(null, "", "{", "[]", """{"v":1""", "\u0000\u0001", """{"v":"x"}""")) {
      wrist.onProjection(junk)
      wrist.onDrain(junk)
      wrist.onReply(junk)
    }
    assertEquals(before, wrist.store.projection)
    assertTrue(wrist.state() is WristState.Ready)
  }

  @Test
  fun `a newer phone asks for an update and nothing is sent`() {
    wrist.onProjection(Fixtures.text("v1_watch.json"))
    val s = ready()
    wrist.onProjection("""{"v": 2, "signedIn": true, "userId": "u1"}""")
    assertEquals(WristState.UpdatePhone, wrist.state())
    link.up = true
    wrist.tap(wrist.taps.stop(s.userId, now, s.single!!))
    scope.advanceUntilIdle()
    assertTrue(link.sent.isEmpty())
  }

  @Test
  fun `opening asks for a look every time and catches up from the Data Layer`() {
    link.latest = Fixtures.text("v1_watch.json")
    wrist.opened()
    scope.advanceUntilIdle()
    wrist.opened()
    scope.advanceUntilIdle()
    assertEquals(2, link.looks)
    assertTrue(wrist.state() is WristState.Ready)
  }

  @Test
  fun `seven days without the phone forget names`() {
    wrist.onProjection(Fixtures.text("v1_watch.json"))
    now += 8 * 24 * 3600_000L
    val s = ready()
    assertEquals("", s.single!!.title)
    assertTrue(s.starts.isEmpty())
  }
}
