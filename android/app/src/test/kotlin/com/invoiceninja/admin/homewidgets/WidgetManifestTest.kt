package com.invoiceninja.admin.homewidgets

import java.io.File
import javax.xml.parsers.DocumentBuilderFactory
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.w3c.dom.Element

/**
 * The widgets' two writers — the Stop receiver and the Start activity — are
 * safe only because nothing outside the app can reach them: not exported, no
 * intent filter (docs/home-screen-widgets.md § The only write is a queued
 * command). An exported one, or one given a filter, could be fired by any
 * app to stop or start a timer.
 */
class WidgetManifestTest {
  private val ns = "http://schemas.android.com/apk/res/android"

  private fun component(tag: String, name: String): Element? {
    // Gradle runs unit tests from the module directory (android/app).
    val doc =
        DocumentBuilderFactory.newInstance()
            .apply { isNamespaceAware = true }
            .newDocumentBuilder()
            .parse(File("src/main/AndroidManifest.xml"))
    val nodes = doc.getElementsByTagName(tag)
    return (0 until nodes.length)
        .map { nodes.item(it) as Element }
        .firstOrNull { it.getAttributeNS(ns, "name") == name }
  }

  private fun assertPrivate(tag: String, name: String) {
    val e = component(tag, name)
    assertNotNull("$name is not declared", e)
    assertEquals("$name must not be exported", "false", e!!.getAttributeNS(ns, "exported"))
    assertEquals("$name must have no intent filter", 0, e.getElementsByTagName("intent-filter").length)
  }

  @Test
  fun theStopReceiverIsPrivate() = assertPrivate("receiver", ".homewidgets.WidgetCommandReceiver")

  @Test
  fun theStartActivityIsPrivate() = assertPrivate("activity", ".homewidgets.WidgetStartActivity")

  /** The timer notification's Stop, Undo and Keep going (docs/timer-everywhere.md). */
  @Test
  fun theTimerNotificationReceiverIsPrivate() = assertPrivate("receiver", ".homewidgets.TimerActionReceiver")

  /** The drain a Stop runs (D3): private, and a short service, which needs no extra permission. */
  @Test
  fun theDrainServiceIsAPrivateShortService() {
    assertPrivate("service", ".homewidgets.TimerDrainService")
    val service = component("service", ".homewidgets.TimerDrainService")!!
    assertEquals("shortService", service.getAttributeNS(ns, "foregroundServiceType"))
  }

  /**
   * The Quick Settings tile (docs/timer-everywhere.md § The Quick Settings
   * tile): exported, as a tile must be, but bindable only by the system UI
   * (BIND_QUICK_SETTINGS_TILE), passive, labelled "Task timer".
   */
  @Test
  fun theQuickSettingsTileIsBoundOnlyByTheSystem() {
    val tile = component("service", ".homewidgets.TimerQuickSettingsTile")
    assertNotNull("the tile is not declared", tile)
    assertEquals("true", tile!!.getAttributeNS(ns, "exported"))
    assertEquals("android.permission.BIND_QUICK_SETTINGS_TILE", tile.getAttributeNS(ns, "permission"))
    assertEquals("@string/tile_task_timer", tile.getAttributeNS(ns, "label"))
    assertEquals(listOf("android.service.quicksettings.action.QS_TILE"), actions(tile))
    // Never an active tile: one isn't bound when the shade opens, so it
    // would show a name drawn while unlocked on the Lock Screen.
    val meta = tile.getElementsByTagName("meta-data")
    val active =
        (0 until meta.length)
            .map { meta.item(it) as Element }
            .firstOrNull { it.getAttributeNS(ns, "name") == "android.service.quicksettings.ACTIVE_TILE" }
    assertEquals(null, active)
  }

  /** A long-press on the tile opens Device Settings through the deep-link receiver. */
  @Test
  fun theTilesLongPressReachesTheDeepLinkReceiver() {
    val receiver = component("activity", ".DeepLinkReceiverActivity")!!
    assertTrue("android.service.quicksettings.action.QS_TILE_PREFERENCES" in actions(receiver))
  }

  private fun actions(e: Element): List<String> {
    val nodes = e.getElementsByTagName("action")
    return (0 until nodes.length).map { (nodes.item(it) as Element).getAttributeNS(ns, "name") }
  }
}
