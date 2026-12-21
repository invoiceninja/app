package com.invoiceninja.admin.homewidgets

import android.app.Application
import android.content.Context
import android.content.Intent
import android.content.pm.ShortcutInfo
import android.content.pm.ShortcutManager
import android.graphics.Color
import android.graphics.drawable.Icon
import androidx.test.core.app.ApplicationProvider
import com.invoiceninja.admin.DeepLinkReceiverActivity
import com.invoiceninja.admin.R
import org.xmlpull.v1.XmlPullParser
import java.io.File
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.After
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.shadow.api.Shadow
import org.robolectric.shadows.ShadowShortcutManager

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

  /** On again, as it ships, for any test class after this one. */
  @After
  fun restore() {
    PinShortcuts.shipped = true
    PinShortcuts.rateLimited = { it.isRateLimitingActive }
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
    val pins = parse(golden()).timer!!.pins
    assertEquals("Start Daily standup", PinShortcuts.longLabel(context, null, pins[0]))
    val long = pins[0].copy(title = "Quarterly planning workshop")
    assertEquals("Quarterly planning workshop", PinShortcuts.longLabel(context, null, long))
    // The short label is the pin's name alone.
    assertEquals("Daily standup", PinShortcuts.shortLabel(context, null, pins[0]))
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
  fun signingOutRemovesThemAndLeavesAHomeScreenCopyNamelessButUsable() {
    write(golden())
    // The user dragged the first one to the home screen.
    val placed = manager.dynamicShortcuts.first { it.id == "pin:co1:pin1" }
    manager.requestPinShortcut(placed, null)
    write(golden().put("signedIn", false))
    assertTrue(manager.dynamicShortcuts.none { it.id.startsWith(PinShortcuts.PREFIX) })
    val home: ShortcutInfo = manager.pinnedShortcuts.first { it.id == "pin:co1:pin1" }
    // The snapshot's word, in the app's language (the golden file's "T:" key).
    assertEquals("T:pin_shortcut_hidden_label", home.shortLabel.toString())
    assertEquals("T:pin_shortcut_hidden_label", home.longLabel.toString())
    // Its intent is kept (the relabel sets none, and Android keeps fields an
    // update leaves unset), so a tap still starts the pin after sign-in;
    // Robolectric's ShortcutManager replaces the whole shortcut instead.
    assertNull(PinShortcuts.hidden(context, null, "pin:co1:pin1").intent)
    // Signed in again: offered again, with its name.
    write(golden())
    val back = manager.pinnedShortcuts.first { it.id == "pin:co1:pin1" }
    assertEquals("Daily standup", back.shortLabel.toString())
  }

  @Test
  fun appLockLeavesAHomeScreenCopyNameless() {
    write(golden())
    manager.requestPinShortcut(manager.dynamicShortcuts.first { it.id == "pin:co1:pin1" }, null)
    write(golden().put("appLock", true))
    assertTrue(manager.dynamicShortcuts.none { it.id.startsWith(PinShortcuts.PREFIX) })
    assertEquals(
        "T:pin_shortcut_hidden_label",
        manager.pinnedShortcuts.first { it.id == "pin:co1:pin1" }.shortLabel.toString(),
    )
  }

  @Test
  fun aRemovedPinOrAnotherCompanysKeepsItsNameOnTheHomeScreen() {
    write(golden())
    manager.requestPinShortcut(manager.dynamicShortcuts.first { it.id == "pin:co1:pin1" }, null)
    // The pin removed: it is disabled (checked on a device), never renamed.
    val removed = golden().apply { timer().put("pins", JSONArray()) }
    write(removed)
    assertEquals("Daily standup", manager.pinnedShortcuts.first { it.id == "pin:co1:pin1" }.shortLabel.toString())
    // Another company active: the same.
    val other =
        golden().put("activeCompanyId", "co2").apply {
          getJSONArray("companies").put(JSONObject(getJSONArray("companies").getJSONObject(0).toString()).put("id", "co2"))
        }
    write(other)
    assertEquals("Daily standup", manager.pinnedShortcuts.first { it.id == "pin:co1:pin1" }.shortLabel.toString())
  }

  @Test
  fun aDisabledShortcutSaysWhyAndHowToRemoveIt() {
    val snapshot = parse(golden().apply { timer().put("pins", JSONArray()) })
    assertEquals(
        "T:pin_shortcut_removed",
        PinShortcuts.message(context, snapshot, PinShortcuts.Off.REMOVED, "pin:co1:pin1"),
    )
    // The English fallback, with no snapshot.
    assertEquals(
        "This pin was removed in Invoice Ninja. Long-press to remove.",
        PinShortcuts.message(context, null, PinShortcuts.Off.REMOVED, "pin:co1:pin1"),
    )
    val english = golden().apply { put("strings", JSONObject()) }
    assertEquals(
        "Switch to Acme Studio in Invoice Ninja to use this shortcut",
        PinShortcuts.message(context, parse(english), PinShortcuts.Off.OTHER_COMPANY, "pin:co1:pin1"),
    )
  }

  @Test
  fun signedOutAndAppLockAreNamelessTheRestAreNot() {
    assertTrue(PinShortcuts.nameless(null))
    assertTrue(PinShortcuts.nameless(parse(golden().put("signedIn", false))))
    assertTrue(PinShortcuts.nameless(parse(golden().put("appLock", true))))
    assertFalse(PinShortcuts.nameless(parse(golden())))
    assertFalse(PinShortcuts.nameless(parse(golden().put("activeCompanyId", "co2"))))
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
    assertEquals(listOf("shortcut", "shortcut"), queued().map { it.getString("source") })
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

  // The order: pins ranked first among the dynamic shortcuts, the manifest's
  // creates New Task, New Invoice, New Expense.

  @Test
  fun thePinsAreRankedFirstAndSecond() {
    write(golden())
    assertEquals(
        listOf("pin:co1:pin1" to 0, "pin:co1:pin2" to 1),
        manager.dynamicShortcuts.sortedBy { it.rank }.map { it.id to it.rank },
    )
  }

  @Test
  fun theManifestCreatesAreTaskInvoiceExpense() {
    val parser = context.resources.getXml(R.xml.shortcuts)
    val ids = mutableListOf<String>()
    while (parser.next() != XmlPullParser.END_DOCUMENT) {
      if (parser.eventType == XmlPullParser.START_TAG && parser.name == "shortcut") {
        ids += parser.getAttributeValue("http://schemas.android.com/apk/res/android", "shortcutId")
      }
    }
    assertEquals(listOf("new_task", "new_invoice", "new_expense"), ids)
  }

  /**
   * What Pixel's Launcher3 shows, by its own rule (PopupPopulator
   * .sortAndFilterShortcuts, ported): manifest shortcuts before dynamic ones,
   * each by rank, four at most, of which up to two dynamic ones replace the
   * manifest's last. So two pins drop New Expense, never a pin.
   */
  @Test
  fun launcher3ShowsTaskInvoiceThenThePins() {
    data class S(val id: String, val manifest: Boolean, val rank: Int)
    fun launcher3(all: List<S>): List<String> {
      val sorted = all.sortedWith(compareBy<S>({ !it.manifest }, { it.rank }))
      if (sorted.size <= 4) return sorted.map { it.id }
      val kept = mutableListOf<S>()
      var dynamic = 0
      for (s in sorted) {
        if (kept.size < 4) {
          kept += s
          if (!s.manifest) dynamic++
          continue
        }
        if (!s.manifest && dynamic < 2) {
          dynamic++
          kept.removeAt(kept.size - dynamic)
          kept += s
        }
      }
      return kept.map { it.id }
    }
    val creates = listOf(S("new_task", true, 0), S("new_invoice", true, 1), S("new_expense", true, 2))
    assertEquals(
        listOf("new_task", "new_invoice", "pin1", "pin2"),
        launcher3(creates + listOf(S("pin1", false, 0), S("pin2", false, 1))),
    )
    assertEquals(
        listOf("new_task", "new_invoice", "new_expense", "pin1"),
        launcher3(creates + listOf(S("pin1", false, 0))),
    )
  }

  // A running pin: Stop, with a stop icon, and a tap queues that session's Stop.

  private fun running(json: JSONObject = golden(), since: Long = 1791972000000L): JSONObject =
      json.apply {
        timer().getJSONArray("pins").getJSONObject(0).put("running", true).put("runningSince", since)
      }

  @Test
  fun aRunningPinReadsStopWithAStopIcon() {
    val pin = parse(running()).timer!!.pins[0]
    assertTrue(pin.running)
    assertEquals("Stop Daily standup", PinShortcuts.longLabel(context, null, pin))
    assertEquals(PinShortcuts.Glyph.STOP, PinShortcuts.look(pin).glyph)
    write(running())
    val shortcut = manager.dynamicShortcuts.first { it.id == "pin:co1:pin1" }
    assertEquals("T:pin_shortcut_stop".replace(":name", "Daily standup"), shortcut.longLabel.toString())
    assertEquals(1791972000000L, shortcut.intent!!.getLongExtra(WidgetStartActivity.EXTRA_STOP_SINCE, 0))
    // Not running: no Stop in its intent.
    write(golden())
    val idle = manager.dynamicShortcuts.first { it.id == "pin:co1:pin1" }
    assertEquals(0L, idle.intent!!.getLongExtra(WidgetStartActivity.EXTRA_STOP_SINCE, 0))
  }

  @Test
  fun runningNeedsItsSessionStart() {
    val noSince = golden().apply { timer().getJSONArray("pins").getJSONObject(0).put("running", true) }
    assertFalse(parse(noSince).timer!!.pins[0].running)
  }

  private fun tapStop(since: Long) {
    Robolectric.buildActivity(
            WidgetStartActivity::class.java,
            Intent(context, WidgetStartActivity::class.java)
                .setAction(Intent.ACTION_VIEW)
                .putExtra(WidgetStartActivity.EXTRA_TASK, "t2")
                .putExtra(WidgetStartActivity.EXTRA_COMPANY, "co1")
                .putExtra(WidgetStartActivity.EXTRA_USER, "u1")
                .putExtra(WidgetStartActivity.EXTRA_PIN, "pin1")
                .putExtra(WidgetStartActivity.EXTRA_STOP_SINCE, since),
        )
        .create()
  }

  @Test
  fun aRunningPinsTapQueuesTheStopOfThatSession() {
    WidgetStore.writeSnapshot(context, running().toString())
    tapStop(1791972000000L)
    val stop = queued().single()
    assertEquals("stop", stop.getString("kind"))
    assertEquals("t2", stop.getString("taskId"))
    assertEquals(1791972000000L, stop.getLong("runningSince"))
  }

  @Test
  fun aStaleStopOrAStartOfARunningPinQueuesNothing() {
    // Another session since: the shortcut showed an older one.
    WidgetStore.writeSnapshot(context, running(since = 1791975600000L).toString())
    tapStop(1791972000000L)
    // Stopped since (its Stop not yet redrawn).
    WidgetStore.writeSnapshot(context, golden().toString())
    tapStop(1791972000000L)
    // Running, its Start not yet redrawn as Stop.
    WidgetStore.writeSnapshot(context, running().toString())
    tap("pin1")
    assertTrue(queued().isEmpty())
  }

  // Signed out and App Lock: the tap waits for sign-in or unlock.

  @Test
  fun aTapSignedOutQueuesAStartForTheUserItWasDrawnFor() {
    WidgetStore.writeSnapshot(context, Fixtures.json("v1_signed_out.json").toString())
    tap("pin1")
    val start = queued().single()
    assertEquals("start", start.getString("kind"))
    assertEquals("u1", start.getString("userId"))
    assertEquals("pin1", start.getString("pin"))
    assertEquals("shortcut", start.getString("source"))
  }

  @Test
  fun aTapUnderAppLockQueuesAStartTheAppChecks() {
    // Under App Lock the snapshot lists no pins, so none is checked here.
    WidgetStore.writeSnapshot(context, golden().put("appLock", true).apply { timer().put("pins", JSONArray()) }.toString())
    tap("pin1")
    assertEquals(listOf("pin1"), queued().map { it.getString("pin") })
  }

  @Test
  fun someoneElseSignedInQueuesNothing() {
    WidgetStore.writeSnapshot(context, golden().put("userId", "u2").toString())
    tap("pin1")
    assertTrue(queued().isEmpty())
  }

  @Test
  fun aTapReportsTheShortcutUsed() {
    WidgetStore.writeSnapshot(context, golden().toString())
    tap("pin2", task = "t3")
    val shadow = Shadow.extract<ShadowShortcutManager>(manager)
    assertEquals(listOf("pin:co1:pin2"), shadow.reportedShortcutsUsed)
  }

  @Test
  fun aCreateShortcutReportsItselfUsed() {
    Robolectric.buildActivity(
            DeepLinkReceiverActivity::class.java,
            Intent(Intent.ACTION_VIEW, android.net.Uri.parse("invoiceninja://app/tasks/new")),
        )
        .create()
    val shadow = Shadow.extract<ShadowShortcutManager>(manager)
    assertEquals(listOf("new_task"), shadow.reportedShortcutsUsed)
  }

  // Labels: alike pins, several companies.

  @Test
  fun alikePinsCarryWhatTellsThemApart() {
    val pin = parse(golden()).timer!!.pins[0].copy(detail = "Acme")
    assertEquals("Daily standup · Acme", PinShortcuts.shortLabel(context, null, pin))
    val short = pin.copy(title = "Standup")
    assertEquals("Start Standup · Acme", PinShortcuts.longLabel(context, null, short))
  }

  @Test
  fun theCompanyIsNamedWhenThereIsMoreThanOneAndItFits() {
    val two =
        golden().apply {
          put("strings", JSONObject())
          getJSONArray("companies").put(JSONObject().put("id", "co2").put("name", "Globex"))
          getJSONArray("companies").getJSONObject(0).put("name", "Acme")
        }
    val snapshot = parse(two)
    val pin = snapshot.timer!!.pins[0].copy(title = "Standup")
    assertEquals("Start Standup · Acme", PinShortcuts.longLabel(context, snapshot, pin))
    // Too long with the company: without it.
    assertEquals("Start Daily standup", PinShortcuts.longLabel(context, snapshot, snapshot.timer!!.pins[0]))
    // One company: never named.
    assertEquals("Start Standup", PinShortcuts.longLabel(context, parse(golden().put("strings", JSONObject())), pin))
  }

  // Icons: the status colour, else the initial; adaptive.

  @Test
  fun anIconIsTheStatusColourElseTheInitial() {
    val pins = parse(golden()).timer!!.pins
    // The golden file's first pin has its status's colour.
    assertEquals(PinShortcuts.Look(PinShortcuts.Glyph.PLAY, Color.parseColor("#7C3AED")), PinShortcuts.look(pins[0]))
    assertEquals(PinShortcuts.Glyph.INITIAL, PinShortcuts.look(pins[1]).glyph)
    assertEquals("O", PinShortcuts.look(pins[1]).initial)
    // A nameless one: plain, no initial, no colour.
    assertEquals(PinShortcuts.Look(PinShortcuts.Glyph.PLAY, 0xFF2F7DC3.toInt()), PinShortcuts.look(null))
    // One reader-visible character, capitalised.
    assertEquals("É", PinShortcuts.initial(" école"))
    assertEquals("👩‍💻", PinShortcuts.initial("👩‍💻 Coding"))
  }

  @Test
  fun aColourThatIsNotHexIsNoColour() {
    val bad = golden().apply { timer().getJSONArray("pins").getJSONObject(0).put("color", "#fff") }
    assertEquals("", parse(bad).timer!!.pins[0].color)
  }

  @Test
  fun theIconIsAdaptiveWithItsOwnBackground() {
    val pins = parse(running()).timer!!.pins
    for (look in listOf(PinShortcuts.look(pins[0]), PinShortcuts.look(pins[1]), PinShortcuts.look(null))) {
      assertEquals(Icon.TYPE_ADAPTIVE_BITMAP, PinShortcuts.icon(context, look).type)
    }
  }

  @Test
  fun theSignatureFollowsRunningColourAndDetail() {
    val pins = PinShortcuts.offered(parse(golden()))
    val before = PinShortcuts.signature(parse(golden()), pins)
    assertTrue(before != PinShortcuts.signature(parse(golden()), PinShortcuts.offered(parse(running()))))
    assertTrue(before != PinShortcuts.signature(parse(golden()), listOf(pins[0].copy(color = "#000000"), pins[1])))
    assertTrue(before != PinShortcuts.signature(parse(golden()), listOf(pins[0].copy(detail = "Acme"), pins[1])))
    assertNull(pins[0].runningSince)
  }

  // A timer open in its form, or one the user may not stop: no Stop.

  private fun inForm(json: JSONObject = running()): JSONObject =
      json.apply { timer().getJSONArray("pins").getJSONObject(0).put("inForm", true) }

  @Test
  fun aRunningPinOpenInItsFormIsThePlainPinAndATapOnlyOpensTheApp() {
    val pin = parse(inForm()).timer!!.pins[0]
    assertFalse(PinShortcuts.stoppable(parse(inForm()), pin))
    assertEquals("Daily standup", PinShortcuts.longLabel(context, null, pin))
    write(inForm())
    val shortcut = manager.dynamicShortcuts.first { it.id == "pin:co1:pin1" }
    assertEquals(0L, shortcut.intent!!.getLongExtra(WidgetStartActivity.EXTRA_STOP_SINCE, 0))
    // A Stop drawn before the form opened queues nothing.
    tapStop(1791972000000L)
    assertTrue(queued().isEmpty())
  }

  @Test
  fun aRunningPinTheBlockSaysCannotBeStoppedIsNoStop() {
    val json =
        running().apply {
          timer().getJSONArray("timers").put(
              JSONObject()
                  .put("companyId", "co1")
                  .put("taskId", "t2")
                  .put("title", "Daily standup")
                  .put("runningSince", 1791972000000L)
                  .put("workedSoFar", 0)
                  .put("canStop", false))
        }
    val snapshot = parse(json)
    val pin = snapshot.timer!!.pins[0]
    assertFalse(PinShortcuts.stoppable(snapshot, pin))
    assertTrue(PinShortcuts.stoppable(parse(running()), parse(running()).timer!!.pins[0]))
    assertEquals(PinShortcuts.Glyph.PLAY, PinShortcuts.look(pin, PinShortcuts.stoppable(snapshot, pin)).glyph)
    WidgetStore.writeSnapshot(context, json.toString())
    tapStop(1791972000000L)
    assertTrue(queued().isEmpty())
  }

  // Another identity: no name stays, whatever a refused sign-out left.

  @Test
  fun anotherUsersHomeScreenPinLosesItsName() {
    write(golden())
    manager.requestPinShortcut(manager.dynamicShortcuts.first { it.id == "pin:co1:pin1" }, null)
    // The sign-out's relabel never landed; now u2 is signed in, no pins.
    write(golden().put("userId", "u2").apply { timer().put("pins", JSONArray()) })
    assertEquals(
        "T:pin_shortcut_hidden_label",
        manager.pinnedShortcuts.first { it.id == "pin:co1:pin1" }.shortLabel.toString(),
    )
  }

  @Test
  fun aPinOfACompanyNoLongerTheUsersLosesItsName() {
    write(golden())
    manager.requestPinShortcut(manager.dynamicShortcuts.first { it.id == "pin:co1:pin1" }, null)
    val elsewhere =
        golden().put("activeCompanyId", "co3").apply {
          getJSONArray("companies").getJSONObject(0).put("id", "co3")
          timer().put("pins", JSONArray())
        }
    write(elsewhere)
    assertEquals(
        "T:pin_shortcut_hidden_label",
        manager.pinnedShortcuts.first { it.id == "pin:co1:pin1" }.shortLabel.toString(),
    )
  }

  // The rate limit: what the pins show waits; the signature stays unstored.

  @Test
  fun whileRateLimitedThePinsWaitAndAreRetried() {
    PinShortcuts.rateLimited = { true }
    write(golden())
    assertTrue(manager.dynamicShortcuts.none { it.id.startsWith(PinShortcuts.PREFIX) })
    PinShortcuts.rateLimited = { false }
    // The same snapshot again: not skipped as unchanged, since nothing was stored.
    write(golden())
    assertEquals(2, manager.dynamicShortcuts.count { it.id.startsWith(PinShortcuts.PREFIX) })
  }

  @Test
  fun whileRateLimitedTheSignOutRelabelStillRuns() {
    write(golden())
    manager.requestPinShortcut(manager.dynamicShortcuts.first { it.id == "pin:co1:pin1" }, null)
    PinShortcuts.rateLimited = { true }
    write(golden().put("signedIn", false))
    assertEquals(
        "T:pin_shortcut_hidden_label",
        manager.pinnedShortcuts.first { it.id == "pin:co1:pin1" }.shortLabel.toString(),
    )
  }
}
