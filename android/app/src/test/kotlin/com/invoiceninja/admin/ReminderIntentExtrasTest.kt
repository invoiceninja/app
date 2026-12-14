package com.invoiceninja.admin

import org.junit.Assert.assertEquals
import org.junit.Test

class ReminderIntentExtrasTest {
  private fun bundle(vararg pairs: Pair<String, Any>): (String) -> Any? {
    val m = mapOf(*pairs)
    return { m[it] }
  }

  @Test
  fun keepsTheReminderButtonsResponse() {
    val kept = ReminderIntentExtras.keep(
      "SELECT_FOREGROUND_NOTIFICATION",
      bundle(
        "payload" to "start",
        "actionId" to "later",
        "notificationId" to 7101,
        "cancelNotification" to true,
        "evil" to "x",
      ),
    )
    assertEquals(
      mapOf(
        "payload" to "start",
        "actionId" to "later",
        "notificationId" to 7101,
        "cancelNotification" to true,
      ),
      kept,
    )
  }

  @Test
  fun keepsATap() {
    assertEquals(
      mapOf("payload" to "log", "notificationId" to 7102),
      ReminderIntentExtras.keep(
        "SELECT_NOTIFICATION",
        bundle("payload" to "log", "notificationId" to 7102),
      ),
    )
  }

  @Test
  fun keepsNothingForAnyOtherIntentOrValue() {
    assertEquals(emptyMap<String, Any>(), ReminderIntentExtras.keep("android.intent.action.MAIN", bundle("payload" to "log")))
    assertEquals(emptyMap<String, Any>(), ReminderIntentExtras.keep("SELECT_NOTIFICATION", bundle("payload" to "anything")))
    assertEquals(
      mapOf("payload" to "start"),
      ReminderIntentExtras.keep("SELECT_FOREGROUND_NOTIFICATION", bundle("payload" to "start", "actionId" to "delete_everything")),
    )
  }
}
