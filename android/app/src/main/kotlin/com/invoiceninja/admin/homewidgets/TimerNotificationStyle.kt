package com.invoiceninja.admin.homewidgets

/**
 * How rich the running timer's notification is drawn, richest first
 * (docs/timer-everywhere.md § A rejected notification style falls back):
 * Android 17's `MetricStyle`, Android 16's `ProgressStyle`, then a plain
 * ongoing notification. `MetricStyle` is built by reflection against a
 * reference the app doesn't compile with, so the system may refuse it when it
 * is built or posted; a refused style is retried one tier down, and a
 * notification is never left out for its style. Plain Kotlin, unit-tested.
 */
enum class TimerNotificationStyle {
  METRIC,
  PROGRESS,
  PLAIN;

  companion object {
    /** Android 17, where `MetricStyle` exists. */
    const val API_METRIC = 37

    /** Android 16, where `ProgressStyle` exists. */
    const val API_PROGRESS = 36

    /** The tiers to try on Android [sdk], richest first. */
    fun tiersFor(sdk: Int): List<TimerNotificationStyle> =
        when {
          sdk >= API_METRIC -> listOf(METRIC, PROGRESS, PLAIN)
          sdk >= API_PROGRESS -> listOf(PROGRESS, PLAIN)
          else -> listOf(PLAIN)
        }

    /**
     * Calls [post] with each of [tiers] in turn until one doesn't throw, and
     * returns that tier; null when every one was refused, each reported to
     * [rejected]. A [SecurityException] — notifications refused outright —
     * is rethrown at once: no style changes that.
     */
    inline fun firstAccepted(
        tiers: List<TimerNotificationStyle>,
        rejected: (TimerNotificationStyle, Exception) -> Unit,
        post: (TimerNotificationStyle) -> Unit,
    ): TimerNotificationStyle? {
      for (tier in tiers) {
        try {
          post(tier)
          return tier
        } catch (e: SecurityException) {
          throw e
        } catch (e: Exception) {
          rejected(tier, e)
        }
      }
      return null
    }
  }
}
