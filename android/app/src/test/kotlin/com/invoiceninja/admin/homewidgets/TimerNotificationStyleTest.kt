package com.invoiceninja.admin.homewidgets

import com.invoiceninja.admin.homewidgets.TimerNotificationStyle.METRIC
import com.invoiceninja.admin.homewidgets.TimerNotificationStyle.PLAIN
import com.invoiceninja.admin.homewidgets.TimerNotificationStyle.PROGRESS
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.fail
import org.junit.Test

/**
 * A notification style the system refuses falls back a tier, so the running
 * timer is never left without its notification (docs/timer-everywhere.md).
 */
class TimerNotificationStyleTest {
  @Test
  fun eachAndroidVersionTriesItsRichestStyleFirst() {
    assertEquals(listOf(METRIC, PROGRESS, PLAIN), TimerNotificationStyle.tiersFor(37))
    assertEquals(listOf(PROGRESS, PLAIN), TimerNotificationStyle.tiersFor(36))
    assertEquals(listOf(PLAIN), TimerNotificationStyle.tiersFor(35))
    assertEquals(listOf(PLAIN), TimerNotificationStyle.tiersFor(26))
  }

  @Test
  fun anAcceptedStyleIsPostedOnce() {
    val tried = mutableListOf<TimerNotificationStyle>()
    val posted =
        TimerNotificationStyle.firstAccepted(TimerNotificationStyle.tiersFor(37), { _, _ -> fail() }) {
          tried += it
        }
    assertEquals(METRIC, posted)
    assertEquals(listOf(METRIC), tried)
  }

  @Test
  fun aRefusedMetricStyleFallsBackToProgress() {
    val tried = mutableListOf<TimerNotificationStyle>()
    val rejected = mutableListOf<TimerNotificationStyle>()
    val posted =
        TimerNotificationStyle.firstAccepted(TimerNotificationStyle.tiersFor(37), { t, _ -> rejected += t }) {
          tried += it
          if (it == METRIC) throw IllegalArgumentException("Invalid style")
        }
    assertEquals(PROGRESS, posted)
    assertEquals(listOf(METRIC, PROGRESS), tried)
    assertEquals(listOf(METRIC), rejected)
  }

  @Test
  fun aRefusedProgressStyleFallsBackToPlain() {
    val posted =
        TimerNotificationStyle.firstAccepted(TimerNotificationStyle.tiersFor(37), { _, _ -> }) {
          if (it != PLAIN) throw RuntimeException("refused")
        }
    assertEquals(PLAIN, posted)
  }

  @Test
  fun everyStyleRefusedPostsNothingAndSaysSo() {
    val rejected = mutableListOf<TimerNotificationStyle>()
    val posted =
        TimerNotificationStyle.firstAccepted(TimerNotificationStyle.tiersFor(36), { t, _ -> rejected += t }) {
          throw IllegalStateException("refused")
        }
    assertNull(posted)
    assertEquals(listOf(PROGRESS, PLAIN), rejected)
  }

  @Test
  fun notificationsRefusedOutrightAreNotRetried() {
    val tried = mutableListOf<TimerNotificationStyle>()
    try {
      TimerNotificationStyle.firstAccepted(TimerNotificationStyle.tiersFor(37), { _, _ -> fail() }) {
        tried += it
        throw SecurityException("no POST_NOTIFICATIONS")
      }
      fail("SecurityException swallowed")
    } catch (e: SecurityException) {
      assertEquals(listOf(METRIC), tried)
    }
  }
}
