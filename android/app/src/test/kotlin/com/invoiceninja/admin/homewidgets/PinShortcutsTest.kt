package com.invoiceninja.admin.homewidgets

import android.app.Application
import android.content.Context
import android.content.Intent
import android.content.pm.ShortcutInfo
import android.content.pm.ShortcutManager
import androidx.test.core.app.ApplicationProvider
import java.io.File
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.After
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/**
 * Pinned timers as launcher shortcuts (docs/pinned-timers.md): what is
 * published from the snapshot, what a home-screen copy becomes when it can't
 * be offered, and what a tap queues.
 */
@RunWith(RobolectricTestRunner::class)
@Config(application = Application::class, sdk = [35])
class PinShortcutsTest {
  private val context: Context = ApplicationProvider.getApplicationContext()
  private val manager = context.getSystemService(ShortcutManager::class.java)!!

  @Before
  fun clean() {
    PinShortcuts.shipped = true
    File(context.noBackupFilesDir, "home_widgets").deleteRecursively()
    context.getSharedPreferences("pin_shortcuts", Context.MODE_PRIVATE).edit().clear().commit()
    manager.removeAllDynamicShortcuts()
  }

  /** Off again, as it ships, for any test class after this one. */
  @After
  fun restore() {
    PinShortcuts.shipped = false
  }

  /** The golden timer snapshot: two pins of the active company, co1. */
  private fun golden(): JSONObject = Fixtures.json("v1_timer.json")

  private fun JSONObject.timer(): JSONObject = getJSONObject("timer")

  private fun write(json: JSONObject) {
    WidgetStore.writeSnapshot(context, json.toString())
    PinShortcuts.update(context)
  }

  private fun parse(json: JSONObject) = WidgetSnapshot.parse(json)

  @Test
  fun theActiveCompanysPinsAreReadInOrder() {
    val pins = PinShortcuts.published(parse(golden()))
    assertEquals(listOf("pin1", "pin2"), pins.map { it.pin })
    assertEquals("pin:co1:pin1", PinShortcuts.id(pins[0]))
    assertEquals("co1", PinShortcuts.companyOf("pin:co1:pin1"))
  }

  @Test
  fun nothingIsPublishedSignedOutUnderAppLockOrWithoutNames() {
    assertTrue(PinShortcuts.published(null).isEmpty())
    assertTrue(PinShortcuts.published(parse(golden().put("signedIn", false))).isEmpty())
    assertTrue(PinShortcuts.published(parse(golden().put("appLock", true))).isEmpty())
    val nameless = golden().apply { timer().put("names", false) }
    assertTrue(PinShortcuts.published(parse(nameless)).isEmpty())
    // Pins of a company no longer active are never offered.
    assertTrue(PinShortcuts.published(parse(golden().put("activeCompanyId", "co2"))).isEmpty())
  }

  @Test
  fun atMostTwoArePublished() {
    val many = golden()
    val pins = JSONArray()
    for (i in 0 until 5) {
      pins.put(JSONObject().put("companyId", "co1").put("taskId", "t$i").put("pin", "p$i").put("title", "Pin $i"))
    }
    many.timer().put("pins", pins)
    assertEquals(listOf("p0", "p1"), PinShortcuts.published(parse(many)).map { it.pin })
  }

  @Test
  fun aShortcutOffSaysWhy() {
    val id = "pin:co1:pin1"
    assertEquals(PinShortcuts.Off.SIGNED_OUT, PinShortcuts.offReason(null, id))
    assertEquals(PinShortcuts.Off.SIGNED_OUT, PinShortcuts.offReason(parse(golden().put("signedIn", false)), id))
    assertEquals(PinShortcuts.Off.APP_LOCK, PinShortcuts.offReason(parse(golden().put("appLock", true)), id))
    assertEquals(
        PinShortcuts.Off.OTHER_COMPANY, PinShortcuts.offReason(parse(golden().put("activeCompanyId", "co2")), id))
    assertEquals(PinShortcuts.Off.REMOVED, PinShortcuts.offReason(parse(golden()), id))
  }

  @Test
  fun theLongLabelSaysStartWhenItFits() {
    assertEquals("Start Daily standup", PinShortcuts.longLabel(context, null, "Daily standup"))
    val long = "Quarterly planning workshop"
    assertEquals(long, PinShortcuts.longLabel(context, null, long))
  }

  @Test
  fun publishedShortcutsOpenOnlyThePrivateTrampoline() {
    write(golden())
    val shortcuts = manager.dynamicShortcuts.sortedBy { it.rank }
    assertEquals(listOf("pin:co1:pin1", "pin:co1:pin2"), shortcuts.map { it.id })
    assertEquals("Daily standup", shortcuts[0].shortLabel.toString())
    val intent = shortcuts[0].intent!!
    assertEquals(WidgetStartActivity::class.java.name, intent.component!!.className)
    assertEquals(Intent.ACTION_VIEW, intent.action)
    assertEquals("pin1", intent.getStringExtra(WidgetStartActivity.EXTRA_PIN))
    assertEquals("t2", intent.getStringExtra(WidgetStartActivity.EXTRA_TASK))
    assertEquals("u1", intent.getStringExtra(WidgetStartActivity.EXTRA_USER))
    assertTrue("no URL to fire from outside", intent.data == null)
  }

  @Test
  fun signingOutRemovesThemAndLocksAHomeScreenCopyNamelessly() {
    write(golden())
    // The user dragged the first one to the home screen.
    val placed = manager.dynamicShortcuts.first { it.id == "pin:co1:pin1" }
    manager.requestPinShortcut(placed, null)
    write(golden().put("signedIn", false))
    assertTrue(manager.dynamicShortcuts.none { it.id.startsWith(PinShortcuts.PREFIX) })
    val home: ShortcutInfo = manager.pinnedShortcuts.first { it.id == "pin:co1:pin1" }
    // Robolectric's ShortcutManager files a disabled shortcut away without
    // marking it (`isEnabled` stays true), so the disable itself is checked on
    // a device (the R3a spike); the relabel before it is checked here.
    // The snapshot's word, in the app's language (the golden file's "T:" key).
    assertEquals("T:pin_shortcut_hidden_label", home.shortLabel.toString())
    // Signed in again: offered again, with its name.
    write(golden())
    val back = manager.pinnedShortcuts.first { it.id == "pin:co1:pin1" }
    assertEquals("Daily standup", back.shortLabel.toString())
  }

  @Test
  fun anUnchangedSnapshotMakesNoCall() {
    write(golden())
    manager.removeAllDynamicShortcuts()
    write(golden())
    assertTrue("skipped: the same pins, the same names", manager.dynamicShortcuts.isEmpty())
  }

  private fun tap(pin: String, task: String = "t2") {
    Robolectric.buildActivity(
            WidgetStartActivity::class.java,
            Intent(context, WidgetStartActivity::class.java)
                .setAction(Intent.ACTION_VIEW)
                .putExtra(WidgetStartActivity.EXTRA_TASK, task)
                .putExtra(WidgetStartActivity.EXTRA_COMPANY, "co1")
                .putExtra(WidgetStartActivity.EXTRA_USER, "u1")
                .putExtra(WidgetStartActivity.EXTRA_PIN, pin),
        )
        .create()
  }

  private fun queued(): List<JSONObject> = WidgetStore.commands(context).map { JSONObject(it["json"]!!) }

  @Test
  fun aTapQueuesAStartWithThePinThatTheAppOpensOn() {
    // Even while the snapshot's quick-start offer holds: the app opens
    // anyway, and there it can ask about a booking.
    val fresh = golden()
    fresh.timer().getJSONArray("pins").getJSONObject(0).put("validUntil", System.currentTimeMillis() + 3_600_000)
    WidgetStore.writeSnapshot(context, fresh.toString())
    tap("pin1")
    tap("pin2", task = "t3")
    assertEquals(listOf("start", "start"), queued().map { it.getString("kind") })
    assertEquals(listOf("pin1", "pin2"), queued().map { it.getString("pin") })
    assertEquals(listOf("t2", "t3"), queued().map { it.getString("taskId") })
  }

  @Test
  fun everyOfferedPinStaysOfferedThoughOnlyTwoAreInTheMenu() {
    val many = golden()
    val pins = JSONArray()
    for (i in 0 until 4) {
      pins.put(JSONObject().put("companyId", "co1").put("taskId", "t$i").put("pin", "p$i").put("title", "Pin $i"))
    }
    many.timer().put("pins", pins)
    assertEquals(4, PinShortcuts.offered(parse(many)).size)
    assertEquals(2, PinShortcuts.published(parse(many)).size)
  }

  @Test
  fun theSignatureFollowsTheWordsAndTheCompanyNames() {
    val pins = PinShortcuts.offered(parse(golden()))
    val before = PinShortcuts.signature(parse(golden()), pins)
    val words = golden().apply { getJSONObject("strings").put("pin_shortcut_hidden_label", "Minuteur épinglé") }
    assertTrue(before != PinShortcuts.signature(parse(words), pins))
    val renamed = golden().apply { getJSONArray("companies").getJSONObject(0).put("name", "Renamed") }
    assertTrue(before != PinShortcuts.signature(parse(renamed), pins))
  }

  @Test
  fun aRemovedPinOrAnotherTaskQueuesNothing() {
    WidgetStore.writeSnapshot(context, golden().toString())
    tap("gone")
    tap("pin1", task = "t9")
    assertTrue(queued().isEmpty())
  }
}
