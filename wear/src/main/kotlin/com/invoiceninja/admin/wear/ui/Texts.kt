package com.invoiceninja.admin.wear.ui

import android.content.Context
import com.invoiceninja.admin.wear.R
import com.invoiceninja.admin.wear.contract.Durations
import com.invoiceninja.admin.wear.contract.spanText
import com.invoiceninja.admin.wear.model.Notice
import com.invoiceninja.admin.wear.model.TimerView
import com.invoiceninja.admin.wear.model.Where
import com.invoiceninja.admin.wear.model.Words
import java.text.DateFormat
import java.text.SimpleDateFormat
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.util.Date
import java.util.Locale

/**
 * The words every surface shares: times in the watch's own format and zone
 * (on a trip, Since is the watch's local time), the phone's words filled in.
 */
class Texts(private val context: Context, val words: Words) {
  private val timeFormat: DateFormat = android.text.format.DateFormat.getTimeFormat(context)
  private val zone: ZoneId = ZoneId.systemDefault()

  fun time(ms: Long): String = timeFormat.format(Date(ms))

  /** "Since 9:42 AM"; "Since yesterday 9:42 PM" across midnight. */
  fun since(ms: Long, now: Long): String {
    val day = Instant.ofEpochMilli(ms).atZone(zone).toLocalDate()
    val today = Instant.ofEpochMilli(now).atZone(zone).toLocalDate()
    return when {
      day == today -> words.fill("timer_since", "time" to time(ms))
      day == today.minusDays(1) -> words.fill("timer_since_yesterday", "time" to time(ms))
      else -> words.fill("timer_since", "time" to dayTime(ms))
    }
  }

  /** "Mon 6:40 PM" for a moment not today, else the time. */
  fun dayTime(ms: Long, now: Long = System.currentTimeMillis()): String {
    val day = Instant.ofEpochMilli(ms).atZone(zone).toLocalDate()
    if (day == LocalDate.now(zone) && now >= ms) return time(ms)
    val weekday = SimpleDateFormat("EEE", Locale.getDefault()).format(Date(ms))
    return "$weekday ${time(ms)}"
  }

  fun span(from: Long, to: Long): String = spanText(time(from), time(to), (to - from) / 1000)

  fun today(seconds: Long): String = words["today"] + " " + Durations.short(seconds)

  /** "Task 2h 31m of 3h est.", "Task 3h 12m · 12m over", "Task 2h 31m". */
  fun task(timer: TimerView, now: Long): String {
    val worked = timer.taskSeconds(now)
    val estimate = timer.estimate
    return when {
      estimate == null -> context.getString(R.string.task_worked, Durations.short(worked, withSeconds = false))
      worked > estimate ->
          context.getString(
              R.string.task_over,
              Durations.short(worked, withSeconds = false),
              Durations.short(worked - estimate, withSeconds = false),
          )
      else ->
          words.fill(
              "timer_task_of_estimate",
              "worked" to Durations.short(worked, withSeconds = false),
              "estimate" to Durations.estimate(estimate),
          )
    }
  }

  fun where(where: Where): String =
      when (where) {
        Where.WAITING_FOR_PHONE -> context.getString(R.string.where_waiting)
        Where.SYNCING -> words["syncing"]
        Where.ON_PHONE -> context.getString(R.string.where_on_phone)
        Where.SAVED -> context.getString(R.string.where_saved)
        Where.NOT_RECORDED -> context.getString(R.string.where_not_recorded)
      }

  /** "Not recorded · 9:14 – 11:06 AM (1h 52m) on Logo revisions: the task changed on another device". */
  fun notice(notice: Notice, names: Boolean): String {
    val task =
        when {
          names && notice.title.isNotEmpty() -> notice.title
          notice.companyName.isNotEmpty() -> notice.companyName
          else -> context.getString(R.string.a_task)
        }
    val reasonKey = "watch_not_recorded_${notice.reason}"
    val reason = if (notice.reason == "unreachable") context.getString(R.string.unreachable_reason) else words[reasonKey]
    return words.fill(
        "watch_not_recorded",
        "span" to span(notice.from, notice.to),
        "task" to task,
        "reason" to reason,
    )
  }
}
