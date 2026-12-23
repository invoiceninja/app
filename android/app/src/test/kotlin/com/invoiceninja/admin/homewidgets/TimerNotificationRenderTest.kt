package com.invoiceninja.admin.homewidgets

import android.app.Application
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.ComponentName
import android.content.Context
import android.content.ContextWrapper
import android.content.Intent
import android.os.Looper
import androidx.test.core.app.ApplicationProvider
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.concurrent.TimeUnit
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

/**
 * The timer notification as Android posts it (docs/timer-everywhere.md §
 * Android's timer notification renders only from the files), on the oldest
 * Android the app runs on, the first to ask for notification permission and
 * the last before Live Updates: running, two timers, "Still on
 * it?", App Lock, a Stop tapped in it, and signed out. Its buttons go through
 * the real receivers, which also take a forged or empty intent quietly.
 */
@RunWith(RobolectricTestRunner::class)
// Not 36 yet: Robolectric's Android 16 needs a Java 21 test JVM.
@Config(application = Application::class, sdk = [26, 33, 35])
class TimerNotificationRenderTest {
  private val context: Context = ApplicationProvider.getApplicationContext()
  private val manager = context.getSystemService(NotificationManager::class.java)!!
  private val minute = 60_000L
  private val now = System.currentTimeMillis()
  private val today = SimpleDateFormat("yyyy-MM-dd", Locale.US).format(Date(now))

  @Before
  fun clean() {
    File(context.noBackupFilesDir, "home_widgets").deleteRecursively()
    manager.cancelAll()
  }

  private fun timer(
      task: String,
      since: Long = now - 30 * minute,
      stillOnItAt: Long? = now + 5 * 60 * minute,
      company: String = "co1",
  ) =
      JSONObject()
          .put("companyId", company)
          .put("taskId", task)
          .put("title", "Task $task")
          .put("client", "Bramble & Oak Coffee")
          .put("project", "Website")
          .put("runningSince", since)
          .put("workedSoFar", 7200)
          .put("estimate", 10_800)
          .put("canStop", true)
          .put("inForm", false)
          .apply { stillOnItAt?.let { put("stillOnItAt", it) } }

  private fun write(vararg timers: JSONObject, names: Boolean = true, signedIn: Boolean = true) {
    val json = Fixtures.json("v1_timer.json")
    json.put("writtenAt", now - minute).put("signedIn", signedIn).put("appLock", !names)
    json.getJSONObject("timer")
        .put("names", names)
        .put("day", today)
        .put("lastStartDay", today)
        .put("todayStart", if (timers.size == 1) now - 90 * minute else JSONObject.NULL)
        .put("timers", JSONArray(timers.toList()))
        .put("runningCount", timers.size)
    WidgetStore.writeSnapshot(context, json.toString())
  }

  /** Runs everything queued on the widgets' worker, then the main looper. */
  private fun settle() {
    HomeWidgets.worker.submit {}.get(10, TimeUnit.SECONDS)
    shadowOf(Looper.getMainLooper()).idle()
    HomeWidgets.worker.submit {}.get(10, TimeUnit.SECONDS)
  }

  private fun running(): Notification? = shadowOf(manager).getNotification(TimerNotifications.RUNNING_ID)

  private fun stopped(): Notification? = shadowOf(manager).getNotification(TimerNotifications.STOPPED_ID)

  private fun Notification.title() = extras.getCharSequence(Notification.EXTRA_TITLE)?.toString()

  private fun Notification.text() = extras.getCharSequence(Notification.EXTRA_TEXT)?.toString()

  @Test
  fun oneTimer() {
    write(timer("t1"))
    TimerNotifications.update(context)
    val n = running()
    assertNotNull("the running notification", n)
    assertEquals("Task t1", n!!.title())
    assertTrue(n.text()!!.isNotBlank())
    assertTrue("ongoing", n.flags and Notification.FLAG_ONGOING_EVENT != 0)
    assertEquals(TimerNotifications.CHANNEL_ID, n.channelId)
    assertTrue("Stop and Switch", n.actions.size >= 2)
    val public = n.publicVersion!!
    assertFalse("the Lock Screen copy names nothing", "${public.title()} ${public.text()}".contains("Task t1"))
    assertNull(stopped())
  }

  @Test
  fun twoTimers() {
    write(timer("t1"), timer("t2", since = now - 5 * minute, company = "co2"))
    TimerNotifications.update(context)
    val n = running()!!
    assertTrue(n.actions.isNotEmpty())
  }

  @Test
  fun stillOnIt() {
    write(timer("t1", since = now - 7 * 60 * minute, stillOnItAt = now - minute))
    TimerNotifications.update(context)
    val n = running()!!
    assertTrue("asks, with Keep going and Stop", n.actions.size >= 2)
  }

  @Test
  fun appLockNamesNothing() {
    write(timer("t1").put("title", "").put("client", "").put("project", ""), names = false)
    TimerNotifications.update(context)
    val n = running()!!
    assertFalse(n.title().orEmpty().contains("Task t1"))
  }

  @Test
  fun signedOutPostsNothing() {
    write(timer("t1"))
    TimerNotifications.update(context)
    assertNotNull(running())
    write(timer("t1"), signedIn = false)
    TimerNotifications.update(context)
    assertNull(running())
    assertNull(stopped())
  }

  @Test
  fun aCorruptSnapshotPostsNothingAndThrowsNothing() {
    WidgetStore.writeSnapshot(context, "{\"timer\": [")
    TimerNotifications.update(context)
    assertNull(running())
    File(context.noBackupFilesDir, "home_widgets/timer_notification.json").writeText("garbage")
    write(timer("t1"))
    TimerNotifications.update(context)
    assertNotNull("a corrupt record of its own taps is a fresh one", running())
  }

  @Test
  fun stopTappedInTheNotification() {
    write(timer("t1"))
    TimerNotifications.update(context)
    val stop = Intent(TimerActionReceiver.ACTION_STOP).setClass(context, TimerActionReceiver::class.java)
    stop.putExtra("timers", JSONArray().put(timer("t1")).toString())
    context.sendBroadcast(stop)
    settle()
    val commands = WidgetStore.commands(context)
    assertEquals(1, commands.size)
    val command = JSONObject(commands.single()["json"]!!)
    assertEquals("stop", command.getString("kind"))
    assertEquals("t1", command.getString("taskId"))
    assertEquals("u1", command.getString("userId"))
    assertNull("its session is hidden as stopped", running())
    assertNotNull("the stopped card, with Undo", stopped())
  }

  @Test
  fun forgedAndEmptyIntentsAreIgnored() {
    write(timer("t1"))
    TimerNotifications.update(context)
    for (extras in listOf<Intent.() -> Unit>(
        {},
        { putExtra("timers", "not json") },
        { putExtra("timers", "[{\"taskId\":\"t1\"}]") },
        { putExtra("timers", "[7, null, \"x\"]") },
        { putExtra("ids", arrayOf("nope")) },
    )) {
      for (action in listOf(
          TimerActionReceiver.ACTION_STOP, TimerActionReceiver.ACTION_UNDO,
          TimerActionReceiver.ACTION_KEEP_GOING, TimerActionReceiver.ACTION_DISMISSED,
          TimerActionReceiver.ACTION_TICK, "com.invoiceninja.admin.timer.NOPE")) {
        context.sendBroadcast(Intent(action).setClass(context, TimerActionReceiver::class.java).apply(extras))
      }
      context.sendBroadcast(
          Intent(WidgetCommandReceiver.ACTION_STOP).setClass(context, WidgetCommandReceiver::class.java).apply(extras))
    }
    settle()
    assertTrue("nothing queued: ${WidgetStore.commands(context)}", WidgetStore.commands(context).isEmpty())
    assertNotNull("still running", running())
  }

  /**
   * A Stop's drain refused by Android (a background start it didn't allow:
   * `ForegroundServiceStartNotAllowedException` on 12+, `IllegalStateException`
   * before) must lose nothing: the command stays queued for the app's next
   * run, the stopped card says so (LATER, not "Syncing" for ever), and
   * nothing is thrown.
   */
  @Test
  fun aRefusedDrainKeepsTheStopQueuedForTheNextRun() {
    write(timer("t1"))
    TimerNotifications.update(context)
    val sent = TimerActions.stop(context, listOf(TimerBlock.timer(timer("t1"))!!), now)
    assertTrue("a Stop for the active company asks for a drain", sent)
    val refusing =
        object : ContextWrapper(context) {
          override fun startForegroundService(service: Intent): ComponentName? =
              throw IllegalStateException("startForegroundService() not allowed")
        }
    TimerDrainService.start(refusing)
    settle()
    val commands = WidgetStore.commands(context)
    assertEquals("the Stop is still queued", 1, commands.size)
    assertEquals("stop", JSONObject(commands.single()["json"]!!).getString("kind"))
    assertEquals(
        listOf(TimerNotificationState.Phase.LATER),
        WidgetStore.readTimerState(context).stops.map { it.phase })
    assertNotNull("the stopped card stays", stopped())
    assertNull("its session is hidden as stopped", running())
  }

  @Test
  fun theWidgetsStopQueuesOneCommand() {
    write(timer("t1"))
    val stop =
        Intent(WidgetCommandReceiver.ACTION_STOP)
            .setClass(context, WidgetCommandReceiver::class.java)
            .putExtra(WidgetCommandReceiver.EXTRA_TASK, "t1")
            .putExtra(WidgetCommandReceiver.EXTRA_COMPANY, "co1")
            .putExtra(WidgetCommandReceiver.EXTRA_USER, "u1")
            .putExtra(WidgetCommandReceiver.EXTRA_RUNNING_SINCE, now - 30 * minute)
    context.sendBroadcast(stop)
    // Without a start, no command: nothing to name the session by.
    context.sendBroadcast(Intent(stop).putExtra(WidgetCommandReceiver.EXTRA_RUNNING_SINCE, 0L))
    settle()
    assertEquals(1, WidgetStore.commands(context).size)
    assertTrue(WidgetStore.pendingStops(context).containsKey(WidgetStore.stopKey("t1", now - 30 * minute)))
  }

  private fun oldChannel(importance: Int) =
      NotificationChannel("running_timer", "Running timer", importance).also { manager.createNotificationChannel(it) }

  /**
   * "Silent" notifications are off the Lock Screen by default, and low
   * importance is what makes one silent (docs/timer-everywhere.md § The timer
   * notification's channel).
   */
  @Test
  fun theChannelIsOfNormalImportanceWithNoSound() {
    TimerNotifications.ensureChannel(context)
    val channel = manager.getNotificationChannel(TimerNotifications.CHANNEL_ID)
    assertEquals(NotificationManager.IMPORTANCE_DEFAULT, channel.importance)
    assertNull(channel.sound)
    assertFalse(channel.shouldVibrate())
    assertFalse(channel.canShowBadge())
  }

  @Test
  fun theOldSilentChannelIsReplacedOnce() {
    oldChannel(NotificationManager.IMPORTANCE_LOW)
    TimerNotifications.ensureChannel(context)
    assertNull(manager.getNotificationChannel("running_timer"))
    assertEquals(
        NotificationManager.IMPORTANCE_DEFAULT,
        manager.getNotificationChannel(TimerNotifications.CHANNEL_ID).importance)
  }

  @Test
  fun aTimerCategoryTheUserTurnedOffStaysOff() {
    oldChannel(NotificationManager.IMPORTANCE_NONE)
    TimerNotifications.ensureChannel(context)
    assertEquals(
        NotificationManager.IMPORTANCE_NONE,
        manager.getNotificationChannel(TimerNotifications.CHANNEL_ID).importance)
  }

  @Test
  fun onlyAChoiceTheUserMadeIsCarriedOver() {
    val low = NotificationManager.IMPORTANCE_LOW
    val normal = NotificationManager.IMPORTANCE_DEFAULT
    assertEquals(normal, TimerNotifications.channelImportance(null, userSet = false))
    assertEquals(normal, TimerNotifications.channelImportance(low, userSet = false))
    assertEquals(low, TimerNotifications.channelImportance(low, userSet = true))
    assertEquals(
        NotificationManager.IMPORTANCE_HIGH,
        TimerNotifications.channelImportance(NotificationManager.IMPORTANCE_HIGH, userSet = false))
  }

  /** In the header the client and project were cut after a few letters. */
  @Test
  fun theClientLeadsTheTextOnItsOwnLine() {
    write(timer("t1"))
    TimerNotifications.update(context)
    val n = running()!!
    assertEquals("Bramble & Oak Coffee · Website", n.text()!!.lines().first())
    assertEquals(2, n.text()!!.lines().size)
    assertNull(n.extras.getCharSequence(Notification.EXTRA_SUB_TEXT))
  }
}
