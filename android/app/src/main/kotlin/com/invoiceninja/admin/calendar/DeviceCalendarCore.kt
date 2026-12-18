package com.invoiceninja.admin.calendar

import java.util.Calendar
import java.util.TimeZone

/**
 * The pure half of the device calendar reader ([DeviceCalendarChannel];
 * `ChannelDeviceCalendar` in Dart): the channel's arguments, and
 * CalendarContract's values in the channel's words. No Android here, so the
 * JVM tests run it (docs/device-meetings.md).
 */
object DeviceCalendarCore {
  /** The longest window one `events` call reads: a month view and its edges. */
  const val MAX_DAYS = 62L

  /** The most calendars one call reads. */
  const val MAX_CALENDARS = 100

  private const val DAY_MS = 86_400_000L

  data class EventsRequest(val from: Long, val to: Long, val calendarIds: List<String>)

  /** `{from, to (epoch ms), calendarIds}`, or null for anything unusable. A
   * window past [MAX_DAYS] is cut to it. */
  fun eventsRequest(arguments: Any?): EventsRequest? {
    val args = arguments as? Map<*, *> ?: return null
    val from = millis(args["from"]) ?: return null
    val to = millis(args["to"]) ?: return null
    if (to <= from) return null
    val ids =
        (args["calendarIds"] as? List<*>)?.filterIsInstance<String>()?.filter { it.isNotEmpty() }
            ?: return null
    if (ids.isEmpty()) return null
    return EventsRequest(from, minOf(to, from + MAX_DAYS * DAY_MS), ids.take(MAX_CALENDARS))
  }

  private fun millis(v: Any?): Long? {
    val d = (v as? Number)?.toDouble() ?: return null
    if (d.isNaN() || d.isInfinite() || kotlin.math.abs(d) > 8.64e15) return null
    return d.toLong()
  }

  /** `Instances.SELF_ATTENDEE_STATUS` as the channel's answer: 1 accepted,
   * 2 declined, 4 tentative; anything else is no answer. */
  fun response(selfStatus: Int): String =
      when (selfStatus) {
        1 -> "accepted"
        2 -> "declined"
        4 -> "tentative"
        else -> "none"
      }

  /** A calendar's type for the classifier in Dart, from its account type. */
  fun calendarType(accountType: String): String {
    val t = accountType.lowercase()
    return when {
      t == "com.google" -> "google"
      "exchange" in t || t.startsWith("com.microsoft") -> "exchange"
      t == "local" || t == "com.android.calendar" -> "local"
      else -> "caldav"
    }
  }

  /** The event's id, the same on every device: its iCalendar UID, else (a
   * calendar that keeps none) the local row id, marked so. */
  fun externalId(uid: String?, eventId: Long): String =
      uid?.trim()?.takeIf { it.isNotEmpty() } ?: "local:$eventId"

  /**
   * An all-day event's bound as the local midnight of its day. Android keeps
   * all-day events at UTC midnights, which read as the day before west of
   * Greenwich.
   */
  fun allDayLocal(utcMidnight: Long, zone: TimeZone = TimeZone.getDefault()): Long {
    val utc = Calendar.getInstance(TimeZone.getTimeZone("UTC")).apply { timeInMillis = utcMidnight }
    return Calendar.getInstance(zone)
        .apply {
          clear()
          set(utc.get(Calendar.YEAR), utc.get(Calendar.MONTH), utc.get(Calendar.DAY_OF_MONTH))
        }
        .timeInMillis
  }

  /** `Events.STATUS_CANCELED`. */
  fun isCancelled(status: Int): Boolean = status == 2

  /** `Events.AVAILABILITY_FREE`. */
  fun isFree(availability: Int): Boolean = availability == 1

  /** An attendee's email, lowercased, or null; never the user's own. */
  fun attendeeEmail(email: String?, own: Set<String>): String? {
    val e = email?.trim()?.lowercase() ?: return null
    val at = e.indexOf('@')
    if (at < 1 || at == e.length - 1) return null
    return if (e in own) null else e
  }
}
