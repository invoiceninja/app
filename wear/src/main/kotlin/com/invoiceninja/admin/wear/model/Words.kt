package com.invoiceninja.admin.wear.model

/**
 * The words the phone sends in the app's language (`strings`,
 * `kWatchStringKeys`), with English for a key it didn't send. Words a watch
 * shows before any projection, or that only the watch has, are in its own
 * catalog (res/values/strings.xml). `:placeholder`s are filled longest first,
 * as the app's `Localization.lookup` does.
 */
class Words(private val sent: Map<String, String> = emptyMap()) {
  operator fun get(key: String): String = sent[key]?.takeIf { it.isNotBlank() } ?: ENGLISH[key] ?: key

  fun fill(key: String, vararg params: Pair<String, String>): String = fillText(get(key), *params)

  override fun equals(other: Any?): Boolean = other is Words && other.sent == sent

  override fun hashCode(): Int = sent.hashCode()

  companion object {
    fun fillText(text: String, vararg params: Pair<String, String>): String {
      var out = text
      for ((name, value) in params.sortedByDescending { it.first.length }) {
        out = out.replace(":$name", value)
      }
      return out
    }

    /** assets/i18n/en.json's values for `kWatchStringKeys`. */
    val ENGLISH: Map<String, String> =
        mapOf(
            "task" to "Task",
            "today" to "Today",
            "stop" to "Stop",
            "stop_all" to "Stop all",
            "resume" to "Resume",
            "undo" to "Undo",
            "syncing" to "Syncing…",
            "timer_running" to "Timer running",
            "timer_running_count" to ":count timers running",
            "timer_since" to "Since :time",
            "timer_since_yesterday" to "Since yesterday :time",
            "timer_task_of_estimate" to "Task :worked of :estimate est.",
            "timer_started" to "Timer started",
            "timer_stopped_at" to "Stopped at :time",
            "timer_undo_stop" to "Undo Stop",
            "timer_syncs_when_online" to "Syncs when online",
            "timer_stop_not_applied" to "Stop wasn't applied. Open Invoice Ninja to see the timer.",
            "timer_stopped_elsewhere" to "Stopped on another device",
            "timer_still_on_it" to "Still on it?",
            "timer_keep_going" to "Keep going",
            "timer_stop_now" to "Stop now",
            "timer_stopped_earlier" to "Stopped earlier? Pick the time",
            "timer_switch" to "Switch…",
            "booked_from_to" to "Booked :start – :end",
            "start_from_booking" to "From the booking",
            "start_from_now" to "From now",
            "watch_not_recorded" to "Not recorded · :span on :task: :reason",
            "watch_not_recorded_changed" to "the task changed on another device",
            "watch_not_recorded_expired" to "it reached your phone too late",
            "watch_not_recorded_not_allowed" to "you can't change this task",
            "watch_not_recorded_booking" to "the booking changed",
            "watch_not_recorded_missing" to "the task isn't on your phone",
            "watch_not_recorded_unreadable" to "your phone couldn't read it",
        )
  }
}
