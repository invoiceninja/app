package com.invoiceninja.admin.homewidgets

import java.io.File
import java.nio.file.Files
import org.json.JSONArray
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

/**
 * The queued commands a widget or the timer notification writes for the app
 * (docs/home-screen-widgets.md § The only write is a queued command), and the
 * notification's own record, in a temporary folder.
 */
class WidgetStoreTest {
  private lateinit var root: File
  private lateinit var dir: File

  @Before
  fun setUp() {
    root = Files.createTempDirectory("widget-store").toFile()
    dir = File(root, "commands")
  }

  @After
  fun tearDown() {
    root.deleteRecursively()
  }

  private fun stop(id: String, at: Long, task: String = "t1", since: Long = 1000, company: String = "c1") =
      JSONObject()
          .put("v", 1)
          .put("id", id)
          .put("kind", "stop")
          .put("companyId", company)
          .put("taskId", task)
          .put("runningSince", since)
          .put("at", at)

  @Test
  fun commandsComeBackOldestTapFirst() {
    WidgetStore.queueCommand(dir, stop("c", 3))
    WidgetStore.queueCommand(dir, stop("a", 1))
    WidgetStore.queueCommand(dir, stop("b", 2))
    assertEquals(listOf("a.json", "b.json", "c.json"), WidgetStore.commands(dir).map { it["fileId"] })
  }

  @Test
  fun aCommandWhoseIdIsNoFileNameIsStillListedAndDeletable() {
    for (id in listOf("../../escape", "a/b", "x".repeat(200), "", "with space")) {
      WidgetStore.queueCommand(dir, stop(id, 1))
    }
    val listed = WidgetStore.commands(dir)
    assertEquals("every command lands where commands() reads", 5, listed.size)
    assertEquals(5, dir.listFiles()!!.size)
    assertTrue("nothing outside the folder", root.listFiles()!!.all { it == dir })
    for (entry in listed) WidgetStore.deleteCommand(dir, entry["fileId"]!!)
    assertTrue(WidgetStore.commands(dir).isEmpty())
  }

  @Test
  fun strayAndCorruptFilesAreSkippedNotFatal() {
    dir.mkdirs()
    File(dir, "bad.json").writeText("not json")
    File(dir, "binary.json").writeBytes(byteArrayOf(-1, -2, 0))
    File(dir, "notes.txt").writeText("{}")
    File(dir, "weird.json").writeText("""{"kind":"stop","at":"soon"}""")
    File(dir, "sub.json").mkdirs()
    val names = WidgetStore.commands(dir).map { it["fileId"] }.toSet()
    assertTrue("notes.txt" !in names)
    assertTrue("an unreadable command reaches the app, which drops it", "bad.json" in names)
    assertTrue(WidgetStore.pendingStops(dir).values.all { it >= 0 })
  }

  @Test
  fun deleteRefusesAnythingButACommandName() {
    dir.mkdirs()
    val outside = File(root, "keep.json").apply { writeText("{}") }
    WidgetStore.deleteCommand(dir, "../keep.json")
    assertTrue(outside.exists())
  }

  @Test
  fun pendingStopsAreKeyedBySession() {
    WidgetStore.queueCommand(dir, stop("s1", 5_000, task = "t1", since = 1_000))
    WidgetStore.queueCommand(dir, WidgetStore.startCommand("s2", "u", "c1", "t2", 6))
    WidgetStore.queueCommand(
        dir,
        JSONObject()
            .put("id", "all")
            .put("kind", "stopAll")
            .put("at", 7)
            .put(
                "timers",
                JSONArray()
                    .put(JSONObject().put("companyId", "c2").put("taskId", "t3").put("runningSince", 3))
                    .put("garbage")))
    assertEquals(mapOf("t1|1000" to 5_000L), WidgetStore.pendingStops(dir))
    assertEquals(setOf("t1|1000", "t3|3"), WidgetStore.pendingStoppedSessions(dir))
    assertEquals("the stopAll's first timer names its company", 1, WidgetStore.queuedElsewhere(dir, "c1"))
    assertEquals(2, WidgetStore.queuedElsewhere(dir, "c2"))
  }

  @Test
  fun noFolderIsNoCommands() {
    assertTrue(WidgetStore.commands(dir).isEmpty())
    assertTrue(WidgetStore.pendingStops(dir).isEmpty())
  }

  @Test
  fun aCorruptTimerStateIsAFreshOne() {
    root.mkdirs()
    File(root, "timer_notification.json").writeText("{\"stops\": 5")
    assertEquals(TimerNotificationState(), WidgetStore.readTimerState(root))
    File(root, "timer_notification.json").writeText("""{"stops":[{"timer":7},{"phase":"NOPE"}],"keepGoing":{"a":"x"}}""")
    val state = WidgetStore.readTimerState(root)
    assertTrue(state.stops.isEmpty())
  }

  @Test
  fun aTimerStateRoundTrips() {
    val timer =
        TimerBlock.timer(
            JSONObject().put("companyId", "c").put("taskId", "t").put("runningSince", 1_000).put("title", "T"))!!
    val state =
        TimerNotificationState(
            stops = listOf(TimerNotificationState.StopRecord("id", timer, 2_000, TimerNotificationState.Phase.SYNCING, 3_000)),
            keepGoing = mapOf("k" to 4L),
            dismissed = "sig",
        )
    WidgetStore.writeTimerState(root, state)
    assertEquals(state, WidgetStore.readTimerState(root))
    assertTrue("no temp file left", root.listFiles()!!.none { it.name.endsWith(".tmp") })
  }
}
