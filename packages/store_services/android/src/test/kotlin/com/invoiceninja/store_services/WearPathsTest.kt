package com.invoiceninja.store_services

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The Wear relay's decoding in the store build (docs/watch-apps.md): which
 * Data Layer paths it hands to the app, and what bytes it hands over. Anything
 * else is ignored, never a crash. The app module's `WatchRelayTest` checks
 * what the app then does with it, and that the action names agree.
 */
class WearPathsTest {
  @Test
  fun messagesRouteOnlyOnTheirPaths() {
    assertEquals(WearPaths.Route.COMMAND, WearPaths.message("/timer/cmd"))
    assertEquals(WearPaths.Route.LOOK, WearPaths.message("/timer/look"))
    for (path in listOf(null, "", "/timer/cmd/", "/timer/state", "/timer/reply", "/other", "/timer/cmd/../x")) {
      assertEquals(path, WearPaths.Route.IGNORE, WearPaths.message(path))
    }
  }

  @Test
  fun aQueuedCommandIsNamedByAnIdThatCantPathOut() {
    assertTrue(WearPaths.isQueuedCommand("/timer/cmd/3F2A-77"))
    assertFalse(WearPaths.isQueuedCommand("/timer/cmd/"))
    assertFalse(WearPaths.isQueuedCommand("/timer/cmd/../../snapshot"))
    assertFalse(WearPaths.isQueuedCommand("/timer/cmd/a/b"))
    assertFalse(WearPaths.isQueuedCommand("/timer/state"))
    assertFalse(WearPaths.isQueuedCommand("/timer/cmd/" + "a".repeat(65)))
    assertFalse(WearPaths.isQueuedCommand(null))
  }

  @Test
  fun payloadsAreUtf8TextUnderTheLimit() {
    assertEquals("{\"v\":1}", WearPaths.payload("{\"v\":1}".toByteArray()))
    assertEquals("Café ✓", WearPaths.payload("Café ✓".toByteArray()))
    assertNull(WearPaths.payload(null))
    assertNull(WearPaths.payload(ByteArray(0)))
    assertNull(WearPaths.payload(ByteArray(WearPaths.MAX_BYTES + 1) { 'x'.code.toByte() }))
    assertNull(WearPaths.payload(byteArrayOf(0xC3.toByte(), 0x28)))
  }
}
