package com.invoiceninja.admin.wear.contract

import com.invoiceninja.admin.wear.Fixtures
import java.util.Random
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** The projection decode: the phone's golden fixtures, and junk that must never throw. */
class ProjectionCodecTest {
  @Test
  fun `decodes the watch fixture`() {
    val p = Fixtures.projection()
    assertTrue(p.signedIn)
    assertEquals("u1", p.userId)
    assertEquals("co1", p.activeCompanyId)
    assertTrue(p.names)
    assertFalse(p.faceNames)
    assertEquals(listOf("Dev's Electric", "Globex"), p.companies.map { it.name })
    val timer = p.timer!!
    assertTrue(timer.watch)
    assertEquals(21600L, timer.stillOnItAfter)
    assertEquals(3600L, timer.todayDone)
    val running = timer.timers.single()
    assertEquals("Homepage hero redesign", running.title)
    assertEquals(1791972000000L, running.runningSince)
    assertEquals(7800L, running.workedSoFar)
    assertEquals(10800L, running.estimate)
    assertEquals(1791993600000L, running.stillOnItAt)
    val booked = timer.recent[0]
    assertEquals(Booking(1791975600000L, 1791982800000L), booked.booking)
    assertEquals(listOf("booking", "now"), booked.answers.map { it.answer })
    assertEquals(1791975600000L, booked.answers[0].startAt)
    assertNull(booked.answers[1].startAt)
    assertEquals(1792105200000L, timer.recent[1].wristUntil)
    assertNull(timer.recent[2].wristUntil)
    assertEquals(1791817200000L, timer.recent[2].lastWorked)
    assertEquals(listOf("applied", "refused"), p.results.map { it.outcome })
    assertEquals("changed", p.results[1].reason)
    assertEquals(true, p.results[0].saved)
    assertNull(p.results[1].saved)
    // Every word the watch can be sent, unreadable included.
    assertEquals("T:watch_not_recorded_unreadable", p.strings["watch_not_recorded_unreadable"])
  }

  @Test
  fun `the pins the phone adds are tolerated, and forgotten with the names`() {
    val text = Fixtures.text("v1_watch.json")
    assertTrue("the fixture carries pins", text.contains("\"pins\""))
    // Read as before: the pins are ignored, nothing else changes.
    val p = Fixtures.projection()
    assertEquals(3, p.timer!!.recent.size)
    assertEquals(1, p.timer!!.timers.size)
    // Seven days without the phone: no pin's name stays in storage.
    val forgotten = ProjectionCodec.forgetNames(text)!!
    assertFalse(forgotten.contains("Daily standup"))
    assertFalse(forgotten.contains("\"pins\""))
  }

  @Test
  fun `App Lock hides every name`() {
    val p = Fixtures.projection("v1_watch_locked.json")
    assertFalse(p.names)
    assertEquals("", p.timer!!.timers.single().title)
    assertEquals(1, p.timer!!.recent.size)
  }

  @Test
  fun `the signed-out stub is signed out with nothing else`() {
    val p = Fixtures.projection("v1_watch_signed_out.json")
    assertFalse(p.signedIn)
    assertNull(p.userId)
    assertNull(p.timer)
  }

  @Test
  fun `a newer contract asks for an update instead of guessing`() {
    assertEquals(Decoded.TooNew(2), ProjectionCodec.decode("""{"v": 2, "signedIn": true, "userId": "u1"}"""))
    assertTrue(ProjectionCodec.decode(Fixtures.text("v99_future.json")) is Decoded.TooNew)
  }

  @Test
  fun `junk is junk, never a crash`() {
    val junk =
        listOf(
            null,
            "",
            "null",
            "[]",
            "42",
            "\"text\"",
            "{",
            "{}",
            """{"v": "1"}""",
            """{"v": 0}""",
            """{"v": 1e400}""",
            "[".repeat(5000) + "]".repeat(5000),
            "{\"v\":1,\"x\":" + "[".repeat(3000) + "]".repeat(3000) + "}",
            "x".repeat(STATE_MAX_BYTES + 1),
        )
    for (text in junk) {
      val decoded = ProjectionCodec.decode(text)
      assertTrue("$text decoded as $decoded", decoded !is Decoded.Ok || text != null)
    }
    val random = Random(7)
    repeat(500) {
      val bytes = ByteArray(random.nextInt(200)).also(random::nextBytes)
      ProjectionCodec.decode(String(bytes, Charsets.ISO_8859_1))
      ProjectionCodec.decodeDrain(String(bytes, Charsets.ISO_8859_1))
      ProjectionCodec.decodeReply(String(bytes, Charsets.ISO_8859_1))
    }
  }

  @Test
  fun `every field is optional and mistyped fields are skipped`() {
    val p =
        (ProjectionCodec.decode(
                """
                {"v": 1, "signedIn": true, "userId": "u1",
                 "companies": [{"id": 5}, {"id": "co1"}, "x", null],
                 "strings": {"stop": "Stopp", "bad": 3},
                 "timer": {"timers": [{"companyId": "co1"}, {"companyId": "co1", "taskId": "t1", "runningSince": "soon"},
                                      {"companyId": "co1", "taskId": "t2", "runningSince": 5, "estimate": -1}],
                           "recent": [{"companyId": "co1", "taskId": "t3", "answers": [{"answer": "later", "wristUntil": 9}, {"answer": "now"}]}]},
                 "results": [{"id": "r1"}, {"id": "r2", "outcome": "applied", "from": "x"}]}
                """,
            ) as Decoded.Ok)
            .projection
    assertEquals(listOf("co1"), p.companies.map { it.id })
    assertEquals(mapOf("stop" to "Stopp"), p.strings)
    assertEquals(listOf("t2"), p.timer!!.timers.map { it.taskId })
    assertNull(p.timer!!.timers.single().estimate)
    assertTrue(p.timer!!.recent.single().answers.isEmpty())
    assertEquals(listOf("r2"), p.results.map { it.id })
    assertNull(p.results.single().from)
    assertFalse(p.names)
  }

  @Test
  fun `a missing signedIn is signed out`() {
    val p = (ProjectionCodec.decode("""{"v": 1, "userId": "u1"}""") as Decoded.Ok).projection
    assertFalse(p.signedIn)
  }

  @Test
  fun `drain replies and verdicts`() {
    val drain =
        ProjectionCodec.decodeDrain(
            """{"v":1,"kind":"drain","signedIn":true,"synced":false,"waiting":0,"unsent":1,"notApplied":[],
               "results":[{"id":"c1","kind":"stop","outcome":"applied","companyId":"co1","taskId":"t1","saved":false,"priorStop":5}]}""",
        )!!
    assertFalse(drain.synced)
    assertEquals(1, drain.unsent)
    assertEquals(false, drain.results.single().saved)
    assertTrue(ProjectionCodec.decodeDrain("""{"v":1,"kind":"drain","unknown":true}""")!!.unknown)
    assertNull(ProjectionCodec.decodeDrain("""{"v":1,"kind":"other"}"""))
    assertEquals(Reply("c1", true, null), ProjectionCodec.decodeReply("""{"v":1,"id":"c1","status":"queued"}"""))
    assertEquals(
        Reply("c1", false, "wrongUser"),
        ProjectionCodec.decodeReply("""{"v":1,"id":"c1","status":"refused","reason":"wrongUser"}"""),
    )
    assertNull(ProjectionCodec.decodeReply("""{"v":1,"status":"queued"}"""))
  }
}
