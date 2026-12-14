package com.invoiceninja.admin

import android.content.Intent

/**
 * What a time-tracking reminder's tap or button (flutter_local_notifications)
 * may keep on the intent that opens [MainActivity], which strips every other
 * extra (`MainActivity.sanitize`): the plugin reads its response from these.
 *
 * Only the plugin's two launch actions, only its five fields, each read on
 * its own (a forged bundle can throw), and only the payloads and button ids
 * the app itself sends (docs/tracking-reminders.md). A forged intent can do no
 * more than a real reminder's tap.
 */
object ReminderIntentExtras {
  /** [keep] over [intent]'s extras, each read on its own, typed. */
  fun from(intent: Intent): Map<String, Any> = keep(intent.action) { key ->
    runCatching<Any?> {
      when {
        !intent.hasExtra(key) -> null
        key == "notificationId" -> intent.getIntExtra(key, 0)
        key == "cancelNotification" -> intent.getBooleanExtra(key, false)
        else -> intent.getStringExtra(key)
      }
    }.getOrNull()
  }

  private val actions = setOf("SELECT_NOTIFICATION", "SELECT_FOREGROUND_NOTIFICATION")
  private val payloads = setOf("start", "log", "budget", "away")
  private val buttons = setOf("start_timer", "later", "not_today", "log_time")

  /**
   * The extras to put back for an intent with [action], each read through
   * [read] (which returns null for a missing or unreadable one).
   */
  fun keep(action: String?, read: (String) -> Any?): Map<String, Any> {
    if (action !in actions) return emptyMap()
    val payload = read("payload") as? String
    if (payload !in payloads) return emptyMap()
    val out = mutableMapOf<String, Any>("payload" to payload!!)
    (read("actionId") as? String)?.let { if (it in buttons) out["actionId"] = it }
    (read("notificationId") as? Int)?.let { out["notificationId"] = it }
    (read("cancelNotification") as? Boolean)?.let { out["cancelNotification"] = it }
    return out
  }
}
