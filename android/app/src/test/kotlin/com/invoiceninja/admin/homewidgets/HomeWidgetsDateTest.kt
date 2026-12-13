package com.invoiceninja.admin.homewidgets

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** The widgets' `yyyy-MM-dd` reader (`HomeWidgets.parseDate`): only real days. */
class HomeWidgetsDateTest {
  @Test
  fun realDays() {
    assertEquals(HomeWidgets.epochDay(2026, 10, 14), HomeWidgets.parseDate("2026-10-14"))
    assertEquals(HomeWidgets.epochDay(2026, 10, 14), HomeWidgets.parseDate("2026-10-14T09:00:00Z"))
    assertEquals(HomeWidgets.epochDay(2024, 2, 29), HomeWidgets.parseDate("2024-02-29"))
    assertEquals(HomeWidgets.epochDay(2026, 12, 31), HomeWidgets.parseDate("2026-12-31"))
    assertEquals(0L, HomeWidgets.parseDate("1970-01-01"))
  }

  @Test
  fun aDayTheMonthDoesntHaveIsNoDate() {
    // Read as a date, "02-31" was 3 March: "due in N days" two days off.
    for (bad in listOf("2026-02-29", "2026-02-31", "2026-04-31", "2026-06-31", "2026-11-31")) {
      assertNull(bad, HomeWidgets.parseDate(bad))
    }
  }

  @Test
  fun notADate() {
    for (bad in listOf(null, "", "2026-13-01", "2026-00-10", "2026-10-00", "2026-10-32", "26-10-14", "soon")) {
      assertNull("$bad", HomeWidgets.parseDate(bad))
    }
  }
}
