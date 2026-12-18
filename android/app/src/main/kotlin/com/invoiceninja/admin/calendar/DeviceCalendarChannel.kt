package com.invoiceninja.admin.calendar

import android.Manifest
import android.app.Activity
import android.content.ContentUris
import android.content.Context
import android.content.pm.PackageManager
import android.os.Handler
import android.os.Looper
import android.provider.CalendarContract
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

/**
 * `invoice_ninja/device_calendar` (`ChannelDeviceCalendar` in Dart) on
 * Android: the user's calendars and the meetings on them, read through
 * CalendarContract `Instances`, for Tasks' "Meetings to log"
 * (docs/device-meetings.md).
 *
 * Read only: `READ_CALENDAR`, never `WRITE_CALENDAR`, asked only when the
 * user taps Show meetings, after the app's own explanation. An event's
 * description is never read; attendee emails go to Dart only to pick the
 * client, and never leave the device. Activity-scoped: the prompt needs one.
 * The pure parts are [DeviceCalendarCore], tested on the JVM.
 */
class DeviceCalendarChannel(private val activity: Activity, messenger: BinaryMessenger) {
  private val channel = MethodChannel(messenger, CHANNEL)
  private val main = Handler(Looper.getMainLooper())
  private var pendingRequest: MethodChannel.Result? = null

  init {
    channel.setMethodCallHandler { call, result ->
      when (call.method) {
        "access" -> result.success(access())
        "request" -> request(result)
        "calendars" -> read(result) { calendars(it) }
        "events" -> {
          val req = DeviceCalendarCore.eventsRequest(call.arguments)
          if (req == null) result.success(emptyList<Any>()) else read(result) { events(it, req) }
        }
        else -> result.notImplemented()
      }
    }
  }

  private fun granted(): Boolean =
      activity.checkSelfPermission(Manifest.permission.READ_CALENDAR) == PackageManager.PERMISSION_GRANTED

  private fun prefs() = activity.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

  /** Asked before and refused is "denied": the app points to Settings and
   * never asks again. */
  private fun access(): String =
      when {
        granted() -> "granted"
        prefs().getBoolean(ASKED, false) -> "denied"
        else -> "notAsked"
      }

  private fun request(result: MethodChannel.Result) {
    if (access() != "notAsked") return result.success(access())
    // The prompt is up already: this one answers with where it stands.
    if (pendingRequest != null) return result.success(access())
    pendingRequest = result
    activity.requestPermissions(arrayOf(Manifest.permission.READ_CALENDAR), REQUEST_CODE)
  }

  /** From [Activity.onRequestPermissionsResult]; whether it was ours. A
   * prompt dismissed without an answer (no results) leaves it not asked. */
  fun onPermissionResult(requestCode: Int, grantResults: IntArray): Boolean {
    if (requestCode != REQUEST_CODE) return false
    if (grantResults.isNotEmpty()) prefs().edit().putBoolean(ASKED, true).apply()
    pendingRequest?.success(access())
    pendingRequest = null
    return true
  }

  private fun read(result: MethodChannel.Result, query: (Context) -> List<Map<String, Any?>>) {
    if (!granted()) return result.success(emptyList<Any>())
    val app = activity.applicationContext
    worker.execute {
      val list =
          runCatching { query(app) }
              .onFailure { android.util.Log.w("DeviceCalendar", "Calendar not read: ${it.javaClass.simpleName}") }
              .getOrDefault(emptyList())
      main.post { result.success(list) }
    }
  }

  private fun calendars(context: Context): List<Map<String, Any?>> {
    val out = mutableListOf<Map<String, Any?>>()
    context.contentResolver
        .query(
            CalendarContract.Calendars.CONTENT_URI,
            arrayOf(
                CalendarContract.Calendars._ID,
                CalendarContract.Calendars.CALENDAR_DISPLAY_NAME,
                CalendarContract.Calendars.ACCOUNT_NAME,
                CalendarContract.Calendars.ACCOUNT_TYPE,
                CalendarContract.Calendars.CALENDAR_COLOR,
                CalendarContract.Calendars.OWNER_ACCOUNT,
                CalendarContract.Calendars.CALENDAR_ACCESS_LEVEL,
            ),
            "${CalendarContract.Calendars.VISIBLE} = 1",
            null,
            null,
        )
        ?.use { c ->
          while (c.moveToNext()) {
            out +=
                mapOf(
                    "id" to c.getLong(0).toString(),
                    "name" to (c.getString(1) ?: ""),
                    "account" to (c.getString(2) ?: ""),
                    "type" to DeviceCalendarCore.calendarType(c.getString(3) ?: ""),
                    "color" to c.getInt(4),
                    "owner" to (c.getString(5) ?: ""),
                    "readOnly" to (c.getInt(6) < CalendarContract.Calendars.CAL_ACCESS_CONTRIBUTOR),
                )
          }
        }
    return out
  }

  private fun events(context: Context, req: DeviceCalendarCore.EventsRequest): List<Map<String, Any?>> {
    val resolver = context.contentResolver
    // The user's own addresses, never sent as attendees: the accounts' names.
    // Not the calendars' owners, which on a calendar shared with the user is
    // someone else (who may be the very attendee that names the client).
    val own = mutableSetOf<String>()
    resolver
        .query(
            CalendarContract.Calendars.CONTENT_URI,
            arrayOf(CalendarContract.Calendars.ACCOUNT_NAME),
            null,
            null,
            null,
        )
        ?.use { c ->
          while (c.moveToNext()) {
            c.getString(0)?.let { own += it.lowercase() }
          }
        }
    val uri =
        CalendarContract.Instances.CONTENT_URI.buildUpon()
            .also {
              ContentUris.appendId(it, req.from)
              ContentUris.appendId(it, req.to)
            }
            .build()
    val placeholders = req.calendarIds.joinToString(",") { "?" }
    val rows = mutableListOf<MutableMap<String, Any?>>()
    val eventIds = mutableListOf<Long>()
    resolver
        .query(
            uri,
            arrayOf(
                CalendarContract.Instances.EVENT_ID,
                CalendarContract.Instances.UID_2445,
                CalendarContract.Instances.CALENDAR_ID,
                CalendarContract.Instances.CALENDAR_DISPLAY_NAME,
                CalendarContract.Instances.TITLE,
                CalendarContract.Instances.EVENT_LOCATION,
                CalendarContract.Instances.BEGIN,
                CalendarContract.Instances.END,
                CalendarContract.Instances.ALL_DAY,
                CalendarContract.Instances.AVAILABILITY,
                CalendarContract.Instances.SELF_ATTENDEE_STATUS,
                CalendarContract.Instances.STATUS,
            ),
            "${CalendarContract.Instances.CALENDAR_ID} IN ($placeholders)",
            req.calendarIds.toTypedArray(),
            "${CalendarContract.Instances.BEGIN} ASC",
        )
        ?.use { c ->
          while (c.moveToNext()) {
            val eventId = c.getLong(0)
            val allDay = c.getInt(8) == 1
            val begin = c.getLong(6)
            val end = c.getLong(7)
            eventIds += eventId
            rows +=
                mutableMapOf(
                    "eventId" to eventId,
                    "id" to DeviceCalendarCore.externalId(c.getString(1), eventId),
                    "calendarId" to c.getLong(2).toString(),
                    "calendarName" to (c.getString(3) ?: ""),
                    "title" to (c.getString(4) ?: ""),
                    "location" to (c.getString(5) ?: ""),
                    "start" to if (allDay) DeviceCalendarCore.allDayLocal(begin) else begin,
                    "end" to if (allDay) DeviceCalendarCore.allDayLocal(end) else end,
                    "allDay" to allDay,
                    "free" to DeviceCalendarCore.isFree(c.getInt(9)),
                    "response" to DeviceCalendarCore.response(c.getInt(10)),
                    "cancelled" to DeviceCalendarCore.isCancelled(c.getInt(11)),
                )
          }
        }
    val attendees = attendees(context, eventIds.distinct(), own)
    return rows.map { r ->
      val id = r.remove("eventId") as Long
      r["attendees"] = attendees[id] ?: emptyList<String>()
      r
    }
  }

  private fun attendees(context: Context, eventIds: List<Long>, own: Set<String>): Map<Long, List<String>> {
    val out = mutableMapOf<Long, MutableList<String>>()
    for (chunk in eventIds.chunked(200)) {
      context.contentResolver
          .query(
              CalendarContract.Attendees.CONTENT_URI,
              arrayOf(CalendarContract.Attendees.EVENT_ID, CalendarContract.Attendees.ATTENDEE_EMAIL),
              "${CalendarContract.Attendees.EVENT_ID} IN (${chunk.joinToString(",") { "?" }})",
              chunk.map { it.toString() }.toTypedArray(),
              null,
          )
          ?.use { c ->
            while (c.moveToNext()) {
              val email = DeviceCalendarCore.attendeeEmail(c.getString(1), own) ?: continue
              out.getOrPut(c.getLong(0)) { mutableListOf() } += email
            }
          }
    }
    return out
  }

  fun dispose() {
    channel.setMethodCallHandler(null)
    pendingRequest?.success(access())
    pendingRequest = null
  }

  companion object {
    /** Same name as `ChannelDeviceCalendar.kChannel`. */
    const val CHANNEL = "invoice_ninja/device_calendar"

    private const val REQUEST_CODE = 7361
    private const val PREFS = "device_calendar"
    private const val ASKED = "asked"

    private val worker = Executors.newSingleThreadExecutor()
  }
}
