package com.invoiceninja.admin.wear.model

import com.invoiceninja.admin.wear.contract.Answer
import com.invoiceninja.admin.wear.contract.RecentTask

/** What every surface on the wrist shows, worked out by [WristModel.reduce]. */
sealed interface WristState {
  /** No projection yet: asking the phone (D3). After a minute, "Still looking". */
  data class Looking(val stillLooking: Boolean) : WristState

  /** A paired phone without Invoice Ninja: "Install on your phone". */
  data object NoPhoneApp : WristState

  /** A newer contract than this watch app knows: nothing is sent. */
  data object UpdatePhone : WristState

  data object SignedOut : WristState

  data class Ready(
      val userId: String,
      /** Names in the app and on the tile (false under App Lock, D7). */
      val names: Boolean,
      /** Names on complications and the watch's own notifications. */
      val faceNames: Boolean,
      val rtl: Boolean,
      val words: Words,
      /** Where starts go (D16): "Starts in Dev's Electric". */
      val activeCompanyName: String,
      /** The running timers span companies: each is told apart by its company. */
      val multiCompany: Boolean,
      /** The user has more than one company: the start list says where starts go. */
      val severalCompanies: Boolean,
      /** Newest first. */
      val running: List<TimerView>,
      /** The last wrist stop, for its 15 minutes of Undo. */
      val stopped: StoppedView?,
      val starts: List<StartRow>,
      val todaySeconds: Long,
      /** Commands that haven't reached the phone: "2 changes waiting for phone". */
      val waiting: Int,
      /** Set when the quick starts have run out: "as of Mon 6:40 PM". */
      val asOf: Long?,
      val stillOnItAfter: Long?,
      /** Refused commands whose "Not recorded" the watch has yet to post. */
      val notices: List<Notice>,
  ) : WristState {
    val single: TimerView?
      get() = running.singleOrNull()

    /** The one timer, past its Still on it? moment. */
    fun stillOnIt(now: Long): TimerView? = single?.takeIf { it.stillOnItAt != null && now >= it.stillOnItAt }
  }
}

/** Where a wrist command's time is (DESIGN § Stopped): never "Saved" before the server has it. */
enum class Where {
  /** Not yet on the phone. */
  WAITING_FOR_PHONE,

  /** On the phone, not yet answered. */
  SYNCING,

  /** Applied on the phone; its outbox hasn't reached the server. */
  ON_PHONE,

  SAVED,

  NOT_RECORDED,
}

data class TimerView(
    val companyId: String,
    val taskId: String,
    val title: String,
    val client: String,
    val companyName: String,
    val runningSince: Long,
    val workedSoFar: Long,
    val estimate: Long?,
    val canStop: Boolean,
    val inForm: Boolean,
    val stillOnItAt: Long?,
    /** Started on this wrist and not yet answered: its tap and action. */
    val wristStart: WristStart?,
) {
  fun sessionSeconds(now: Long): Long = ((now - runningSince) / 1000).coerceAtLeast(0)

  fun taskSeconds(now: Long): Long = workedSoFar + sessionSeconds(now)

  /** What tells two timers apart: the company when they differ, else the client. */
  fun subtitle(multiCompany: Boolean): String = if (multiCompany) companyName else client
}

/** A start made on the wrist: Wrong task? and Cancel for its first seconds (D12). */
data class WristStart(
    val actionId: String,
    val at: Long,
    val answer: String?,
    val bookedStart: Long?,
    val bookedEnd: Long?,
    val where: Where,
    /** The start as this watch sent it (its tap, or the booking's start): what a cancelStart names. */
    val from: Long,
)

data class StoppedItem(
    val companyId: String,
    val taskId: String,
    val title: String,
    val client: String,
    val runningSince: Long,
    val stopAt: Long,
) {
  val seconds: Long
    get() = ((stopAt - runningSince) / 1000).coerceAtLeast(0)
}

/** The stamped card: Undo Stop and Change end time for 15 minutes, Undo from 800 ms. */
data class StoppedView(
    val actionId: String,
    /** The Stop's tap: what Undo sends as `stoppedAt`. */
    val at: Long,
    val items: List<StoppedItem>,
    val where: Where,
) {
  val undoUntil: Long
    get() = at + UNDO_WINDOW_MS

  /** Undo takes taps only from here, so a second press can't flip the stop back. */
  val undoArmedAt: Long
    get() = at + UNDO_GUARD_MS

  companion object {
    const val UNDO_WINDOW_MS = 15 * 60 * 1000L
    const val UNDO_GUARD_MS = 800L
  }
}

/** A row in the start list. */
sealed class StartRow {
  abstract val recent: RecentTask

  /** One tap starts it, until [wristUntil]. */
  data class Plain(override val recent: RecentTask, val wristUntil: Long) : StartRow()

  /** A booked job: the answers the phone worked out in advance (D4). */
  data class Booked(override val recent: RecentTask, val answers: List<Answer>) : StartRow()

  /** Nothing the phone offered for now: Open on phone. */
  data class NeedsPhone(override val recent: RecentTask) : StartRow()

  /** Under App Lock, the one row: Resume last task, with its company and stop time. */
  data class ResumeLast(override val recent: RecentTask, val companyName: String, val startable: Boolean) :
      StartRow()
}

/** A refused command's notice: "Not recorded · 9:14 – 11:06 AM (1h 52m) on …: …". */
data class Notice(
    val actionId: String,
    val commandId: String,
    val companyId: String,
    val taskId: String,
    val title: String,
    val companyName: String,
    /** `watch_not_recorded_<reason>`'s reason. */
    val reason: String,
    val from: Long,
    val to: Long,
)
