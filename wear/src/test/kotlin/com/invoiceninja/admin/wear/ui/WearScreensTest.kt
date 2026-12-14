package com.invoiceninja.admin.wear.ui

import android.graphics.Bitmap
import androidx.compose.runtime.Composable
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasText
import androidx.activity.ComponentActivity
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollToNode
import androidx.wear.compose.material3.AppScaffold
import com.invoiceninja.admin.wear.Fixtures
import com.invoiceninja.admin.wear.Fixtures.NOW
import com.invoiceninja.admin.wear.contract.Answer
import com.invoiceninja.admin.wear.contract.Decoded
import com.invoiceninja.admin.wear.contract.Projection
import com.invoiceninja.admin.wear.contract.ProjectionCodec
import com.invoiceninja.admin.wear.contract.RecentTask
import com.invoiceninja.admin.wear.model.PhoneStatus
import com.invoiceninja.admin.wear.model.StartRow
import com.invoiceninja.admin.wear.model.StoppedItem
import com.invoiceninja.admin.wear.model.StoppedView
import com.invoiceninja.admin.wear.model.TimerView
import com.invoiceninja.admin.wear.model.WristAction
import com.invoiceninja.admin.wear.model.WristModel
import com.invoiceninja.admin.wear.model.WristState
import com.invoiceninja.admin.wear.model.WristTaps
import java.io.File
import java.time.ZoneId
import java.util.TimeZone
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/**
 * Every root screen and state, rendered on a round 1.4" watch under
 * Robolectric: what it says, what TalkBack hears, which taps it takes, and a
 * PNG of each in build/wear/renders for a person to look at (not a golden:
 * fonts differ by machine).
 */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [35], qualifiers = "w227dp-h227dp-small-notlong-round-watch-xhdpi-keyshidden-nonav")
class WearScreensTest {
  @get:Rule val compose = createAndroidComposeRule<ComponentActivity>()

  private val zone = ZoneId.of("UTC")
  private val taps = WristTaps()
  private val calls = mutableListOf<String>()

  @Before
  fun utc() {
    TimeZone.setDefault(TimeZone.getTimeZone("UTC"))
  }

  private val on =
      object : WristCallbacks {
        override fun stop(timer: TimerView, stopAt: Long?) {
          calls += "stop ${timer.taskId}"
        }

        override fun stopAll(timers: List<TimerView>) {
          calls += "stopAll ${timers.size}"
        }

        override fun start(task: RecentTask) {
          calls += "start ${task.taskId}"
        }

        override fun startBooked(task: RecentTask, answer: Answer) {
          calls += "booked ${task.taskId} ${answer.answer}"
        }

        override fun switchTo(from: TimerView, to: RecentTask, answer: Answer?, switchAt: Long?) {
          calls += "switch ${from.taskId} ${to.taskId}"
        }

        override fun cancel(timer: TimerView) {
          calls += "cancel ${timer.taskId}"
        }

        override fun wrongTask(timer: TimerView, to: RecentTask) {
          calls += "wrong ${to.taskId}"
        }

        override fun undo(stopped: StoppedView) {
          calls += "undo"
        }

        override fun changeEndTime(stopped: StoppedView, item: StoppedItem, stopAt: Long) {
          calls += "end"
        }

        override fun keepGoing(timer: TimerView) {
          calls += "keep"
        }

        override fun openOnPhone(companyId: String?, taskId: String?) {
          calls += "phone $taskId"
        }

        override fun installOnPhone() {
          calls += "install"
        }

        override fun firstRunDone() {
          calls += "done"
        }

        override fun pickStopTime(timer: TimerView) {
          calls += "pickStop"
        }

        override fun pickSwitchTime(from: TimerView) {
          calls += "pickSwitch"
        }

        override fun pickEndTime(stopped: StoppedView, item: StoppedItem) {
          calls += "pickEnd"
        }

        override fun booked(task: RecentTask, from: TimerView?) {
          calls += "open booked ${task.taskId}"
        }

        override fun noticesSeen(actionIds: Set<String>) {
          calls += "seen ${actionIds.size}"
        }
      }

  private fun projection(edit: JSONObject.() -> Unit = {}): Projection {
    val o = JSONObject(Fixtures.text("v1_watch.json"))
    o.edit()
    return (ProjectionCodec.decode(o.toString()) as Decoded.Ok).projection
  }

  private fun english(o: JSONObject) {
    // The words the app sends (the fixture's are placeholders).
    o.put("strings", JSONObject(com.invoiceninja.admin.wear.model.Words.ENGLISH))
  }

  private fun state(p: Projection?, actions: List<WristAction> = emptyList(), now: Long = NOW): WristState =
      WristModel.reduce(p, false, PhoneStatus.PRESENT, actions, now, zone)

  private fun show(name: String, frame: Frame, content: @Composable () -> Unit = { RootScreen(frame, on) }) {
    compose.setContent {
      androidx.compose.runtime.CompositionLocalProvider(LocalClock provides { NOW }) { WristTheme { AppScaffold { content() } } }
    }
    compose.waitForIdle()
    render(name)
  }

  /** The window as drawn, round like the watch (PixelCopy doesn't run under Robolectric). */
  private fun render(name: String) {
    val view = compose.activity.window.decorView
    val bitmap = Bitmap.createBitmap(view.width, view.height, Bitmap.Config.ARGB_8888)
    val canvas = android.graphics.Canvas(bitmap)
    val round = android.graphics.Path().apply { addCircle(view.width / 2f, view.height / 2f, view.width / 2f, android.graphics.Path.Direction.CW) }
    canvas.drawColor(0xFF2A2A2E.toInt())
    canvas.clipPath(round)
    view.draw(canvas)
    val dir = File(System.getProperty("wear.renders") ?: "build/renders").also { it.mkdirs() }
    File(dir, "$name.png").outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
  }

  @Test
  fun firstRunAndMessages() {
    show("looking", Frame(WristState.Looking(false), NOW))
    compose.onNodeWithText("Looking for your phone…").assertExists()
  }

  @Test
  fun stillLooking() {
    show("still_looking", Frame(WristState.Looking(true), NOW))
    compose.onNodeWithText("Still looking").assertExists()
  }

  @Test
  fun noPhoneApp() {
    show("no_phone_app", Frame(WristState.NoPhoneApp, NOW))
    compose.onNodeWithText("Install on your phone").assertExists()
    compose.onNodeWithText("Open on phone").performClick()
    assertEquals(listOf("install"), calls)
  }

  @Test
  fun signedOut() {
    show("signed_out", Frame(WristState.SignedOut, NOW))
    compose.onNodeWithText("Signed out").assertExists()
    compose.onNodeWithText("Open on phone").performClick()
    assertEquals(listOf("phone null"), calls)
  }

  @Test
  fun updatePhone() {
    show("update_phone", Frame(WristState.UpdatePhone, NOW))
    compose.onNodeWithText("Update Invoice Ninja on your phone").assertExists()
  }

  @Test
  fun firstRun() {
    show("first_run", Frame(state(projection(::english)), NOW, firstRunDone = false))
    compose.onNodeWithText("Your timers are here").assertExists()
    compose.onNodeWithText("Done").performClick()
    assertEquals(listOf("done"), calls)
  }

  @Test
  fun running() {
    show("running", Frame(state(projection(::english)), NOW))
    compose.onNodeWithText("1:30:00").assertExists()
    compose.onNodeWithText("Homepage hero redesign").assertExists()
    compose.onNodeWithText("Task 3h 40m of 3h est.").assertDoesNotExist()
    compose.onNodeWithText("⇄ Switch: turn the crown").assertExists()
    // Stop is on the edge, says what it stops, and nothing tappable is above it.
    compose.onNodeWithContentDescription("Stop Homepage hero redesign").performClick()
    assertEquals(listOf("stop t1"), calls)
    // TalkBack's hero: one element, updated each minute.
    compose.onNode(hasContentDescription("Homepage hero redesign, running 1h 30m, Since 10:00 AM", substring = true)).assertExists()
  }

  @Test
  fun runningOverEstimate() {
    val p = projection {
      english(this)
      getJSONObject("timer").getJSONArray("timers").getJSONObject(0).put("workedSoFar", 9000)
    }
    show("running_over_estimate", Frame(state(p), NOW))
    // Under the crown, below the edge.
    compose.onNodeWithTag("root").performScrollToNode(hasText("Task 4h · 1h over"))
    compose.onNodeWithText("Task 4h · 1h over").assertExists()
  }

  @Test
  fun runningFirstSeconds() {
    val p = projection(::english)
    val s = state(p) as WristState.Ready
    val stop = taps.stop("u1", NOW - 20_000, s.single!!)
    val start = taps.start("u1", NOW - 4000, (s.starts[1] as StartRow.Plain).recent)
    show("running_first_seconds", Frame(state(p, listOf(stop, start)), NOW))
    compose.onNodeWithText("Wrong task? Turn the crown").assertExists()
    compose.onNodeWithText("Waiting for phone").assertExists()
    compose.onNodeWithTag("ring").assertExists()
    compose.onNodeWithContentDescription("Cancel the start of Logo refresh").performClick()
    assertEquals(listOf("cancel t2"), calls)
  }

  @Test
  fun runningFromTheBookingWithThePhoneAway() {
    val p = projection(::english)
    val s = state(p) as WristState.Ready
    val booked = s.starts[0] as StartRow.Booked
    val stop = taps.stop("u1", NOW - 60_000, s.single!!)
    val start = taps.startBooked("u1", NOW - 30_000, booked.recent, booked.answers[0])
    show("running_from_booking", Frame(state(p, listOf(stop, start)), NOW))
    compose.onNodeWithText("Service call: 14 Elm St").assertExists()
    compose.onNodeWithText("From the booking (11:00 AM)").assertExists()
    compose.onNodeWithText("Waiting for phone").assertExists()
  }

  @Test
  fun runningUnderAppLock() {
    val p = (ProjectionCodec.decode(Fixtures.text("v1_watch_locked.json").let { JSONObject(it).apply(::english).toString() }) as Decoded.Ok).projection
    show("running_app_lock", Frame(state(p), NOW))
    compose.onNodeWithText("Timer running").assertExists()
    compose.onNodeWithText("Homepage hero redesign").assertDoesNotExist()
  }

  @Test
  fun twoTimersTwoCompanies() {
    val p = projection {
      english(this)
      getJSONObject("timer").getJSONArray("timers").put(
          JSONObject()
              .put("companyId", "co2")
              .put("taskId", "g1")
              .put("title", "Unit 4B: leaking tap")
              .put("client", "Harbor Property")
              .put("runningSince", NOW - 760_000)
              .put("workedSoFar", 0)
              .put("canStop", true),
      )
    }
    show("two_timers", Frame(state(p), NOW))
    compose.onNodeWithText("2 timers").assertExists()
    compose.onNodeWithText("Dev's Electric").assertExists()
    compose.onNodeWithText("Globex").assertExists()
    // A 48 dp Stop each, never one button stopping two.
    compose.onNodeWithContentDescription("Stop Unit 4B: leaking tap").performClick()
    assertEquals(listOf("stop g1"), calls)
  }

  private fun idle(edit: JSONObject.() -> Unit = {}): Projection = projection {
    english(this)
    getJSONObject("timer").put("timers", JSONArray())
    edit()
  }

  @Test
  fun nothingRunning() {
    show("idle", Frame(state(idle()), NOW))
    compose.onNodeWithText("Nothing running").assertExists()
    compose.onNodeWithText("Starts in Dev's Electric").assertExists()
    compose.onNodeWithText("Service call: 14 Elm St").performClick()
    assertEquals(listOf("open booked t4"), calls)
  }

  @Test
  fun nothingRunningOneCompany() {
    show(
        "idle_one_company",
        Frame(state(idle { put("companies", JSONArray().put(JSONObject().put("id", "co1").put("name", "Dev's Electric"))) }), NOW),
    )
    compose.onNodeWithText("Starts in Dev's Electric").assertDoesNotExist()
    compose.onNodeWithTag("root").performScrollToNode(hasContentDescription("Start Logo refresh"))
    compose.onNodeWithContentDescription("Start Logo refresh").performClick()
    assertEquals(listOf("start t2"), calls)
  }

  @Test
  fun nothingRunningUnderAppLock() {
    val p = projection {
      english(this)
      put("names", false)
      val timer = getJSONObject("timer")
      timer.put("timers", JSONArray())
      timer.put("recent", JSONArray().put(timer.getJSONArray("recent").getJSONObject(1).put("title", "").put("client", "")))
    }
    show("idle_app_lock", Frame(state(p), NOW))
    compose.onNodeWithText("Resume last task").assertExists()
  }

  @Test
  fun phoneNotOpenedForDays() {
    show("idle_stale", Frame(state(idle(), now = 1792105200000L + 1), 1792105200000L + 1))
    compose.onNodeWithText("Open Invoice Ninja on your phone to start tasks here.").assertExists()
  }

  @Test
  fun changesWaiting() {
    val p = projection(::english)
    val s = state(p) as WristState.Ready
    val stop = taps.stop("u1", NOW - 20 * 60_000, s.single!!)
    val keep = taps.keepGoing("u1", NOW - 19 * 60_000, s.single!!)
    show("idle_waiting", Frame(state(p, listOf(stop, keep)), NOW))
    compose.onNodeWithText("2 changes waiting for phone").assertExists()
  }

  @Test
  fun stoppedFirst800ms() {
    val p = projection(::english)
    val s = state(p) as WristState.Ready
    val stop = taps.stop("u1", NOW - 200, s.single!!)
    show("stopped_first_800ms", Frame(state(p, listOf(stop)), NOW))
    compose.onNodeWithText("Waiting for phone").assertExists()
    compose.onNodeWithTag("edge").assertIsNotEnabled()
    compose.onNodeWithTag("root").performScrollToNode(hasText("Change end time"))
    compose.onNodeWithText("Change end time").assertExists()
  }

  @Test
  fun stoppedSaved() {
    val p = projection(::english)
    val s = state(p) as WristState.Ready
    val stop = taps.stop("u1", NOW - 60_000, s.single!!)
    val saved =
        stop.copy(
            delivery = com.invoiceninja.admin.wear.model.Delivery.QUEUED,
            results =
                mapOf(
                    stop.id to
                        com.invoiceninja.admin.wear.contract.CommandResult(
                            stop.id, "stop", "applied", null, NOW, "co1", "t1", null, null, null, true, NOW,
                        ),
                ),
        )
    show("stopped_saved", Frame(state(p, listOf(saved)), NOW))
    compose.onNodeWithText("Saved to Invoice Ninja").assertExists()
    compose.onNodeWithTag("edge").assertIsEnabled().performClick()
    assertEquals(listOf("undo"), calls)
  }

  @Test
  fun bothStopped() {
    val p = projection {
      english(this)
      getJSONObject("timer").getJSONArray("timers").put(
          JSONObject().put("companyId", "co2").put("taskId", "g1").put("title", "Unit 4B: leaking tap").put("runningSince", NOW - 760_000).put("canStop", true),
      )
    }
    val s = state(p) as WristState.Ready
    val stop = taps.stopAll("u1", NOW - 5000, s.running)
    show("both_stopped", Frame(state(p, listOf(stop)), NOW))
    compose.onNodeWithText("Both stopped").assertExists()
  }

  @Test
  fun stillOnIt() {
    val at = 1791993600000L + 161_000
    show("still_on_it", Frame(state(projection(::english), now = at), at))
    compose.onNodeWithText("Still on it?").assertExists()
    compose.onNodeWithText("Keep going").performClick()
    compose.onNodeWithContentDescription("Stop now · bills 6h 2m").performClick()
    assertEquals(listOf("keep", "stop t1"), calls)
  }

  @Test
  fun notRecordedInTheApp() {
    // Notifications off: the refused start is said in the app until read.
    val p = projection(::english)
    val s = state(p) as WristState.Ready
    val start = taps.start("u1", NOW - 600_000, (s.starts[1] as StartRow.Plain).recent)
    val refused =
        start.copy(
            results =
                mapOf(
                    start.id to
                        com.invoiceninja.admin.wear.contract.CommandResult(
                            start.id, "quickStart", "refused", "changed", NOW, "co1", "t2", NOW - 600_000, null, null, null, NOW,
                        ),
                ),
        )
    show("not_recorded", Frame(state(p, listOf(refused)), NOW))
    compose.onNodeWithText("Not recorded").assertExists()
    compose.onNodeWithText("Done").performClick()
    assertEquals(listOf("seen 1"), calls)
  }

  @Test
  fun ambientRunning() {
    show("ambient_running", Frame(state(projection(::english)), NOW, ambient = true, burnIn = true))
    compose.onNodeWithText("1h 30m").assertExists()
    compose.onNodeWithText("Homepage hero redesign").assertDoesNotExist()
  }

  @Test
  fun ambientIdle() {
    show("ambient_idle", Frame(state(idle()), NOW, ambient = true))
    compose.onNodeWithText("Nothing running").assertExists()
  }

  @Test
  fun bookedJob() {
    val s = state(projection(::english)) as WristState.Ready
    val booked = s.starts[0] as StartRow.Booked
    show("booked", Frame(s, NOW)) { BookedScreen(booked.recent, booked.answers, s.words, NOW) { calls += it.answer } }
    compose.onNodeWithText("Booked 11:00 AM – 1:00 PM").assertExists()
    compose.onNodeWithText("From the booking").performClick()
    compose.onNodeWithText("From now").performClick()
    assertEquals(listOf("booking", "now"), calls)
  }

  @Test
  fun bookedLaterToday() {
    val s = state(projection(::english)) as WristState.Ready
    val booked = s.starts[0] as StartRow.Booked
    val early = booked.recent.booking!!.start - 3600_000
    show("booked_later", Frame(s, early)) {
      BookedScreen(booked.recent, listOf(booked.answers[1]), s.words, early) { calls += it.answer }
    }
    compose.onNodeWithText("Start now").assertExists()
    compose.onNodeWithText("Moves the 11:00 AM booking to now").assertExists()
  }

  @Test
  fun stoppedAtPresets() {
    val s = state(projection(::english)) as WristState.Ready
    val timer = s.single!!
    show("stopped_at", Frame(s, NOW)) {
      PickTimeScreen(PickRequest("Stopped at…", timer.runningSince, NOW, timer.runningSince) { calls += "at $it" }, s.words)
    }
    compose.onNodeWithText("11:00 AM").performClick()
    assertEquals(listOf("at ${NOW - 1_800_000}"), calls)
    compose.onNodeWithText("Pick").performClick()
    compose.onNodeWithTag("fine").assertExists()
    render("stopped_at_fine")
  }
}
