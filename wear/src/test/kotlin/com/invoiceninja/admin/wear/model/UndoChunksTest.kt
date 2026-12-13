package com.invoiceninja.admin.wear.model

import com.invoiceninja.admin.homewidgets.WatchRelayCheck
import com.invoiceninja.admin.wear.Fixtures
import com.invoiceninja.admin.wear.Fixtures.NOW
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Test

/** 6: Undo after a Stop all of more than six timers is chunked, never a throw under the finger. */
class UndoChunksTest {
  @Test
  fun undoOfSevenIsTwoQueuedCommands() {
    val items = (1..7).map { StoppedItem("co1", "t1", "Task $it", "", NOW - it * 60_000L, NOW - 1000) }
    val stopped = StoppedView("a", NOW - 1000, items, Where.WAITING_FOR_PHONE)
    val undos = WristTaps().undoStop("u1", NOW, stopped) { TimerInfo(it.title) }
    assertEquals(2, undos.size)
    assertEquals(7, undos.sumOf { it.effects.size })
    val state = JSONObject(Fixtures.text("v1_watch.json"))
    for (u in undos) {
      assertEquals("queued", WatchRelayCheck.check(u.payload.toByteArray(), state, NOW, emptySet()).reason)
    }
  }
}
