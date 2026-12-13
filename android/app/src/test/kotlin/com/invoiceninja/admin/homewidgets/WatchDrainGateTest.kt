package com.invoiceninja.admin.homewidgets

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Review fix 3 (docs/watch-apps.md): a second watch command while the drain
 * job runs must never schedule the job again — JobScheduler stops a running
 * job it is handed again, and its engine with it, mid-drain. The running job
 * drains once more instead.
 */
class WatchDrainGateTest {
  @Test
  fun aCommandWhileTheJobRunsDrainsAgainInsteadOfRescheduling() {
    val gate = WatchDrainGate()
    assertEquals(WatchDrainGate.Ask.SCHEDULE, gate.request(pending = false))
    gate.started()
    assertEquals(WatchDrainGate.Ask.AGAIN, gate.request(pending = true))
    assertTrue("drains once more", gate.takeAgain())
    assertFalse(gate.takeAgain())
    assertFalse("nothing waits", gate.finished())
    assertEquals(WatchDrainGate.Ask.SCHEDULE, gate.request(pending = false))
  }

  @Test
  fun aScheduledJobNotYetRunningIsLeftToDrainIt() {
    val gate = WatchDrainGate()
    assertEquals(WatchDrainGate.Ask.NOTHING, gate.request(pending = true))
  }

  @Test
  fun aCommandBetweenTheLastDrainAndTheEndSchedulesAnother() {
    val gate = WatchDrainGate()
    gate.started()
    assertFalse(gate.takeAgain())
    assertEquals(WatchDrainGate.Ask.AGAIN, gate.request(pending = true))
    assertTrue("the end owes one more drain", gate.finished())
    assertEquals(WatchDrainGate.Ask.SCHEDULE, gate.request(pending = false))
  }

  @Test
  fun aStoppedJobForgetsItsRun() {
    val gate = WatchDrainGate()
    gate.started()
    gate.request(pending = true)
    gate.stopped()
    assertEquals(WatchDrainGate.Ask.NOTHING, gate.request(pending = true))
    assertEquals(WatchDrainGate.Ask.SCHEDULE, gate.request(pending = false))
  }
}
