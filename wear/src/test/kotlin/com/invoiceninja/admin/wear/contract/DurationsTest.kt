package com.invoiceninja.admin.wear.contract

import org.junit.Assert.assertEquals
import org.junit.Test

class DurationsTest {
  @Test
  fun `the session is a clock`() {
    assertEquals("0:00:04", Durations.clock(4))
    assertEquals("1:24:07", Durations.clock(5047))
    assertEquals("12:00:00", Durations.clock(43200))
    assertEquals("0:00:00", Durations.clock(-5))
  }

  @Test
  fun `everything else is to the minute`() {
    assertEquals("1h 24m", Durations.short(5047))
    assertEquals("45m", Durations.short(2700))
    assertEquals("2h", Durations.short(7200))
    assertEquals("6h 2m", Durations.short(21720))
    assertEquals("4s", Durations.short(4))
    assertEquals("0m", Durations.short(4, withSeconds = false))
    assertEquals("1m", Durations.short(60))
    assertEquals("26h 5m", Durations.short(93900))
  }

  @Test
  fun `estimates`() {
    assertEquals("3h", Durations.estimate(10800))
    assertEquals("2h 30m", Durations.estimate(9000))
  }

  @Test
  fun `a span drops the first time's AM or PM when both share it`() {
    assertEquals("9:14 – 11:06 AM (1h 52m)", spanText("9:14 AM", "11:06 AM", 6720))
    assertEquals("11:14 AM – 1:06 PM (1h 52m)", spanText("11:14 AM", "1:06 PM", 6720))
    assertEquals("09:14 – 11:06 (1h 52m)", spanText("09:14", "11:06", 6720))
    // Locales put a narrow no-break space before AM / PM.
    val nnbsp = 0x202F.toChar()
    assertEquals("9:14 – 11:06${nnbsp}AM (1h 52m)", spanText("9:14${nnbsp}AM", "11:06${nnbsp}AM", 6720))
  }
}
