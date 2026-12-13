package com.invoiceninja.admin.wear.model

import com.invoiceninja.admin.wear.Fixtures
import com.invoiceninja.admin.wear.Fixtures.NOW
import com.invoiceninja.admin.wear.ui.PickTimes
import java.time.ZoneId
import org.junit.Assert.assertEquals
import org.junit.Test

class WordsAndPickersTest {
  @Test
  fun `the phone's words, English for a missing one, placeholders longest first`() {
    val words = Words(mapOf("stop" to "Stopp", "today" to " "))
    assertEquals("Stopp", words["stop"])
    assertEquals("Today", words["today"])
    assertEquals("Not recorded · 9 – 10 on Logo: the booking changed",
        Words().fill("watch_not_recorded", "span" to "9 – 10", "task" to "Logo", "reason" to Words()["watch_not_recorded_booking"]))
    assertEquals("a-b", Words.fillText(":time-:timeZone", "time" to "a", "timeZone" to "b"))
    assertEquals("no_such_key", words["no_such_key"])
  }

  @Test
  fun `every word the phone sends has an English fallback`() {
    val sent = Fixtures.projection().strings.keys
    for (key in sent) assertEquals(key, true, Words.ENGLISH.containsKey(key))
  }

  @Test
  fun `presets - the last full hour, 30 minutes and an hour ago, inside the session`() {
    val utc = ZoneId.of("UTC")
    // NOW is 11:30; the session began at 10:00.
    assertEquals(listOf(NOW - 1_800_000, NOW - 3_600_000), PickTimes.presets(NOW - 5_400_000, NOW, utc))
    // A session of 20 minutes has none of them.
    assertEquals(emptyList<Long>(), PickTimes.presets(NOW - 1_200_000, NOW, utc))
  }

  @Test
  fun `the crown moves in 5 minutes, 15 fast, inside the session`() {
    val min = NOW - 5_400_000
    assertEquals(NOW, PickTimes.step(NOW, 0, false, min, NOW))
    assertEquals(NOW - 300_000, PickTimes.step(NOW, -1, false, min, NOW))
    assertEquals(NOW - 900_000, PickTimes.step(NOW, -1, true, min, NOW))
    assertEquals(min, PickTimes.step(NOW, -100, true, min, NOW))
    assertEquals(NOW, PickTimes.step(NOW - 300_000, 5, false, min, NOW))
    // From an odd minute, the first step back lands on the 5.
    assertEquals(NOW - 300_000, PickTimes.step(NOW - 60_000, -1, false, min, NOW))
  }
}
