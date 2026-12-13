package com.invoiceninja.admin.homewidgets

/**
 * Whether a watch command schedules [WatchDrainJob] (docs/watch-apps.md §
 * The Wear OS relay lives in the store build). JobScheduler stops a running
 * job that is scheduled again under its id — and the job then gives back the
 * engine mid-drain, which can leave an outbox row unconfirmed — so a command
 * that arrives while the job runs asks it to drain once more instead, and one
 * that arrives while it is only scheduled is left to it. Pure, for
 * `WatchDrainGateTest`.
 */
class WatchDrainGate {
  enum class Ask {
    /** Nothing scheduled or running: schedule the job. */
    SCHEDULE,

    /** The job runs: it drains once more before it ends. */
    AGAIN,

    /** The job is scheduled and will drain it. */
    NOTHING,
  }

  private var running = false
  private var again = false

  /** A command was queued; [pending] is whether the job is scheduled. */
  @Synchronized
  fun request(pending: Boolean): Ask {
    if (running) {
      again = true
      return Ask.AGAIN
    }
    return if (pending) Ask.NOTHING else Ask.SCHEDULE
  }

  @Synchronized
  fun started() {
    running = true
    again = false
  }

  /** After a drain answered: whether to drain once more in this run. */
  @Synchronized
  fun takeAgain(): Boolean {
    val a = again
    again = false
    return a
  }

  /**
   * The job ended (after `jobFinished`): whether a command came in since the
   * last drain, which then needs the job scheduled again.
   */
  @Synchronized
  fun finished(): Boolean {
    val a = again
    running = false
    again = false
    return a
  }

  /** The system stopped the job; it reschedules it itself. */
  @Synchronized
  fun stopped() {
    running = false
    again = false
  }
}
