package com.invoiceninja.admin.wear.contract

/**
 * Durations as the wrist writes them (DESIGN § the running clock): the session
 * as a clock ("1:24:07", the only thing ticking seconds), everything else to
 * the minute ("1h 24m", never "1:24", which reads as a time of day). Pure.
 */
object Durations {
  /** "1:24:07", "0:00:04": hours unpadded, never negative. */
  fun clock(seconds: Long): String {
    val s = seconds.coerceAtLeast(0)
    val h = s / 3600
    val m = (s % 3600) / 60
    val sec = s % 60
    return "$h:${two(m)}:${two(sec)}"
  }

  /**
   * "1h 24m", "45m", "2h"; under a minute "4s" when [seconds] are wanted
   * (Today in a start's first seconds), else "0m" (Always-On shows minutes).
   */
  fun short(seconds: Long, withSeconds: Boolean = true): String {
    val s = seconds.coerceAtLeast(0)
    if (s < 60) return if (withSeconds) "${s}s" else "0m"
    val h = s / 3600
    val m = (s % 3600) / 60
    return when {
      h == 0L -> "${m}m"
      m == 0L -> "${h}h"
      else -> "${h}h ${m}m"
    }
  }

  /** An estimate: "3h", "2h 30m", "45m". */
  fun estimate(seconds: Long): String = short(seconds, withSeconds = false)

  private fun two(n: Long): String = if (n < 10) "0$n" else "$n"
}

/**
 * "9:14 – 11:06 AM (1h 52m)": a span the watch reports, with the first
 * time's AM/PM dropped when both share it.
 */
fun spanText(from: String, to: String, seconds: Long): String {
  // Locales put a narrow no-break space before AM / PM.
  val suffix = Regex("""[\s  ]*([^\d\s  :]+)$""")
  val a = suffix.find(from)?.groupValues?.get(1)
  val b = suffix.find(to)?.groupValues?.get(1)
  val start = if (a != null && a == b) from.replace(suffix, "") else from
  return "$start – $to (${Durations.short(seconds, withSeconds = false)})"
}
