package com.invoiceninja.admin.wear.tile

import android.content.Context
import androidx.test.core.app.ApplicationProvider
import androidx.wear.protolayout.DeviceParametersBuilders
import androidx.wear.watchface.complications.data.ComplicationType
import androidx.wear.watchface.complications.data.LongTextComplicationData
import androidx.wear.watchface.complications.data.RangedValueComplicationData
import androidx.wear.watchface.complications.data.ShortTextComplicationData
import androidx.wear.watchface.complications.data.SmallImageComplicationData
import com.invoiceninja.admin.wear.Fixtures
import com.invoiceninja.admin.wear.Fixtures.NOW
import com.invoiceninja.admin.wear.Link
import com.invoiceninja.admin.wear.Wrist
import com.invoiceninja.admin.wear.complication.TimerComplicationService
import com.invoiceninja.admin.wear.contract.Decoded
import com.invoiceninja.admin.wear.contract.ProjectionCodec
import com.invoiceninja.admin.wear.data.WristStore
import com.invoiceninja.admin.wear.model.FaceModel
import com.invoiceninja.admin.wear.model.FaceView
import com.invoiceninja.admin.wear.model.PhoneStatus
import com.invoiceninja.admin.wear.model.StartRow
import com.invoiceninja.admin.wear.model.Words
import com.invoiceninja.admin.wear.model.WristAction
import com.invoiceninja.admin.wear.model.WristModel
import com.invoiceninja.admin.wear.model.WristState
import com.invoiceninja.admin.wear.ui.NinjaPainter
import java.time.ZoneId
import java.util.TimeZone
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/** The tile's layout and taps, and the complications' data, from the one state. */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [35], qualifiers = "w227dp-h227dp-round-watch-xhdpi")
class TileAndFaceTest {
  private val context = ApplicationProvider.getApplicationContext<Context>()
  private val zone = ZoneId.of("UTC")
  private val device =
      DeviceParametersBuilders.DeviceParameters.Builder()
          .setScreenWidthDp(227)
          .setScreenHeightDp(227)
          .setScreenDensity(2f)
          .setScreenShape(DeviceParametersBuilders.SCREEN_SHAPE_ROUND)
          .setDevicePlatform(DeviceParametersBuilders.DEVICE_PLATFORM_WEAR_OS)
          .build()

  @Before
  fun utc() {
    TimeZone.setDefault(TimeZone.getTimeZone("UTC"))
  }

  private fun projection(edit: JSONObject.() -> Unit = {}) =
      (ProjectionCodec.decode(
              JSONObject(Fixtures.text("v1_watch.json")).apply {
                put("strings", JSONObject(Words.ENGLISH))
                edit()
              }.toString(),
          ) as Decoded.Ok)
          .projection

  private fun state(edit: JSONObject.() -> Unit = {}, actions: List<WristAction> = emptyList(), now: Long = NOW) =
      WristModel.reduce(projection(edit), false, PhoneStatus.PRESENT, actions, now, zone)

  private fun tile(state: WristState, now: Long = NOW): String =
      TimerTile(context).layout(device, state, now).toLayoutElementProto().toString()

  @Test
  fun `the running tile counts by itself and names the task`() {
    val text = tile(state())
    assertTrue(text.contains("Homepage hero redesign"))
    assertTrue(text.contains("Bramble & Oak Coffee"))
    // The session is a dynamic expression with the static fallback.
    assertTrue(text.contains("1:30:00"))
    assertTrue(text.contains("stop|co1|t1|1791972000000"))
  }

  @Test
  fun `the idle tile offers two starts with names, and App Lock one Resume last task`() {
    val idle = tile(state({ getJSONObject("timer").put("timers", JSONArray()) }))
    assertTrue(idle.contains("Service call: 14 Elm St"))
    assertTrue(idle.contains("Logo refresh"))
    assertTrue(idle.contains("start|co1|t2"))
    assertTrue(idle.contains("More tasks"))
    val locked =
        tile(
            state({
              put("names", false)
              val timer = getJSONObject("timer")
              timer.put("timers", JSONArray())
              timer.put("recent", JSONArray().put(timer.getJSONArray("recent").getJSONObject(1).put("title", "")))
            }),
        )
    assertTrue(locked.contains("Resume last task"))
    assertFalse(locked.contains("Logo refresh"))
  }

  @Test
  fun `Still on it and several timers`() {
    val asking = tile(state(now = 1791993600000L + 1000), 1791993600000L + 1000)
    assertTrue(asking.contains("Still on it?"))
    assertTrue(asking.contains("Keep going"))
    assertTrue(asking.contains("Stop now"))
    val two =
        tile(
            state({
              getJSONObject("timer").getJSONArray("timers").put(
                  JSONObject().put("companyId", "co2").put("taskId", "g1").put("title", "Leak").put("runningSince", NOW - 720_000),
              )
            }),
        )
    assertTrue(two.contains("2 timers"))
    // The proto text escapes "·".
    assertTrue(two.contains("+1 more"))
    assertTrue(two.contains("Open timers"))
    assertFalse(two.contains("stop|"))
  }

  @Test
  fun `signed out the tile sends to the phone`() {
    assertTrue(tile(WristState.SignedOut).contains("Open on phone"))
  }

  @Test
  fun `tile taps queue the same commands, and Undo waits 800 ms`() {
    context.getSharedPreferences(WristStore.FILE, 0).edit().clear().commit()
    var now = NOW
    val wrist =
        Wrist(
            context,
            WristStore(context),
            object : Link {
              override suspend fun send(action: WristAction) = false

              override suspend fun look() {}

              override suspend fun phoneStatus() = PhoneStatus.PRESENT

              override suspend fun latestState(): String? = null

              override suspend fun forget(ids: List<String>) {}
            },
            { _, _, _ -> },
            { now },
            TestScope(StandardTestDispatcher()),
        )
    wrist.onProjection(Fixtures.text("v1_watch.json"))
    assertTrue(TileClicks.handle(wrist, "stop|co1|t1|1791972000000", now))
    assertFalse("a second press doesn't stop twice", TileClicks.handle(wrist, "stop|co1|t1|1791972000000|r2", now))
    val stopped = (wrist.state(now) as WristState.Ready).stopped!!
    assertFalse("Undo inside 800 ms", TileClicks.handle(wrist, "undo|${stopped.actionId}|r3", now + 500))
    now += 900
    assertTrue(TileClicks.handle(wrist, "undo|${stopped.actionId}|r4", now))
    assertEquals(1, (wrist.state(now) as WristState.Ready).running.size)
    // A start only for an offered task, and junk does nothing.
    assertFalse(TileClicks.handle(wrist, "start|co1|t3", now))
    assertFalse(TileClicks.handle(wrist, "junk|||", now))
    assertFalse(TileClicks.handle(wrist, null, now))
    assertEquals(listOf("stop", "undoStop"), wrist.store.actions.map { it.kind })
  }

  @Test
  fun `complications hide names unless faceNames, and count by themselves`() {
    val s = state()
    val face = FaceModel.of(s, NOW, { "Since 10:00 AM" }, { "11:30 AM" })
    assertEquals(FaceView.Look.AWAKE, face.look)
    assertNull("names hidden by default", face.title)
    assertEquals(1791972000000L, face.countingFrom)
    val named = FaceModel.of(state({ put("faceNames", true) }), NOW, { "" }, { "" })
    assertEquals("Homepage hero redesign", named.title)
    for (type in listOf(ComplicationType.SHORT_TEXT, ComplicationType.RANGED_VALUE, ComplicationType.LONG_TEXT, ComplicationType.SMALL_IMAGE)) {
      val data = TimerComplicationService.build(context, type, face, NOW)
      when (type) {
        ComplicationType.SHORT_TEXT -> assertTrue(data is ShortTextComplicationData)
        ComplicationType.RANGED_VALUE -> {
          data as RangedValueComplicationData
          assertEquals(10800f, data.max)
        }
        ComplicationType.LONG_TEXT -> assertTrue(data is LongTextComplicationData)
        else -> assertTrue(data is SmallImageComplicationData)
      }
    }
  }

  @Test
  fun `complication states - idle, stopped, still on it, several`() {
    val idle = FaceModel.of(state({ getJSONObject("timer").put("timers", JSONArray()) }), NOW, { "" }, { "" })
    assertEquals(FaceView.Look.DOZE, idle.look)
    assertEquals("Today 1h", idle.long)
    val asking = FaceModel.of(state(now = 1791993600000L + 1), 1791993600000L + 1, { "" }, { "" })
    assertEquals(FaceView.Look.WARY, asking.look)
    val s = state() as WristState.Ready
    val stop = com.invoiceninja.admin.wear.model.WristTaps().stop("u1", NOW - 1000, s.single!!)
    val stopped = FaceModel.of(state(actions = listOf(stop)), NOW, { "" }, { "11:29 AM" })
    assertEquals(FaceView.Look.STAMPED, stopped.look)
    assertEquals("Stopped at 11:29 AM", stopped.long)
    assertEquals("1h 29m", stopped.text)
    assertEquals(FaceView.Look.DOZE, FaceModel.of(WristState.SignedOut, NOW, { "" }, { "" }).look)
  }

  @Test
  fun `the ninja draws every look at every size`() {
    for (look in NinjaPainter.Look.values()) {
      for (px in listOf(24, 48, 96)) {
        val bitmap = NinjaPainter.bitmap(px, look)
        assertEquals(px, bitmap.width)
        // Something is drawn, and the corners stay clear.
        assertTrue((0 until px).any { x -> (0 until px).any { y -> bitmap.getPixel(x, y) ushr 24 != 0 } })
        assertEquals(0, bitmap.getPixel(0, 0) ushr 24)
      }
      NinjaPainter.bitmap(48, look, mono = true)
    }
    // The tile's inline PNGs.
    for (look in NinjaPainter.Look.values()) assertTrue(TimerTileService.image(look).inlineResource!!.data.isNotEmpty())
  }

  @Test
  fun `the start rows the tile can start`() {
    val s = state() as WristState.Ready
    assertTrue(s.starts.any { it is StartRow.Plain })
  }
}
