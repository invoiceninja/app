package com.invoiceninja.admin.calendar

import java.util.Calendar
import java.util.TimeZone
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The device calendar reader's pure half (docs/device-meetings.md): the
 * channel's arguments, and CalendarContract's values in the channel's words.
 */
class DeviceCalendarCoreTest {
  private val day = 86_400_000L

  @Test
  fun anEventsRequestNeedsAWindowAndCalendars() {
    val ok =
        DeviceCalendarCore.eventsRequest(
            mapOf("from" to 1_000L, "to" to 2_000L, "calendarIds" to listOf("3", "", 7, "9")))!!
    assertEquals(listOf("3", "9"), ok.calendarIds)
    assertEquals(1_000L, ok.from)
    assertNull(DeviceCalendarCore.eventsRequest(null))
    assertNull(DeviceCalendarCore.eventsRequest(mapOf("from" to 2, "to" to 1, "calendarIds" to listOf("3"))))
    assertNull(DeviceCalendarCore.eventsRequest(mapOf("from" to 1, "to" to 2, "calendarIds" to listOf<String>())))
    assertNull(DeviceCalendarCore.eventsRequest(mapOf("from" to Double.NaN, "to" to 2, "calendarIds" to listOf("3"))))
  }

  @Test
  fun aWindowPastTwoMonthsIsCut() {
    val r = DeviceCalendarCore.eventsRequest(mapOf("from" to 0L, "to" to 365 * day, "calendarIds" to listOf("1")))!!
    assertEquals(DeviceCalendarCore.MAX_DAYS * day, r.to - r.from)
  }

  @Test
  fun theAnswerToTheInvitation() {
    assertEquals("accepted", DeviceCalendarCore.response(1))
    assertEquals("declined", DeviceCalendarCore.response(2))
    assertEquals("tentative", DeviceCalendarCore.response(4))
    assertEquals("none", DeviceCalendarCore.response(3))
    assertEquals("none", DeviceCalendarCore.response(0))
  }

  @Test
  fun accountTypes() {
    assertEquals("google", DeviceCalendarCore.calendarType("com.google"))
    assertEquals("exchange", DeviceCalendarCore.calendarType("com.google.android.gm.exchange"))
    assertEquals("exchange", DeviceCalendarCore.calendarType("com.microsoft.office.outlook"))
    assertEquals("local", DeviceCalendarCore.calendarType("LOCAL"))
    assertEquals("caldav", DeviceCalendarCore.calendarType("at.bitfire.davdroid"))
  }

  @Test
  fun theIdIsTheEventsUidElseItsLocalRow() {
    assertEquals("abc@google.com", DeviceCalendarCore.externalId(" abc@google.com ", 42))
    assertEquals("local:42", DeviceCalendarCore.externalId("", 42))
    assertEquals("local:42", DeviceCalendarCore.externalId(null, 42))
  }

  @Test
  fun anAllDayEventIsOnItsOwnDayWestOfGreenwich() {
    val newYork = TimeZone.getTimeZone("America/New_York")
    // 17 March 2026, 00:00 UTC: 16 March, 8 PM in New York.
    val utcMidnight =
        Calendar.getInstance(TimeZone.getTimeZone("UTC")).apply { clear(); set(2026, 2, 17) }.timeInMillis
    val local = DeviceCalendarCore.allDayLocal(utcMidnight, newYork)
    val back = Calendar.getInstance(newYork).apply { timeInMillis = local }
    assertEquals(17, back.get(Calendar.DAY_OF_MONTH))
    assertEquals(0, back.get(Calendar.HOUR_OF_DAY))
  }

  @Test
  fun attendeesAreEmailsAndNeverTheUsersOwn() {
    val own = setOf("me@studio.dev")
    assertEquals("jo@acme.com", DeviceCalendarCore.attendeeEmail(" Jo@ACME.com", own))
    assertNull(DeviceCalendarCore.attendeeEmail("ME@studio.dev", own))
    assertNull(DeviceCalendarCore.attendeeEmail("not an email", own))
    assertNull(DeviceCalendarCore.attendeeEmail("@acme.com", own))
    assertNull(DeviceCalendarCore.attendeeEmail(null, own))
  }

  @Test
  fun cancelledIsStatusTwo() {
    assertTrue(DeviceCalendarCore.isCancelled(2))
    assertFalse(DeviceCalendarCore.isCancelled(1))
  }

  @Test
  fun freeIsAvailabilityOne() {
    assertTrue(DeviceCalendarCore.isFree(1))
    assertFalse(DeviceCalendarCore.isFree(0))
    assertFalse(DeviceCalendarCore.isFree(2))
  }
}
