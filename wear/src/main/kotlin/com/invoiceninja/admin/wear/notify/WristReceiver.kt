package com.invoiceninja.admin.wear.notify

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.util.Log
import com.invoiceninja.admin.wear.Wrist
import com.invoiceninja.admin.wear.link.RemotePhone
import com.invoiceninja.admin.wear.model.WristState
import com.invoiceninja.admin.wear.ui.Haptics

/**
 * The notifications' buttons and the alarm for the next state change. Not
 * exported: only this app's PendingIntents reach it. A stop from a
 * notification is stamped when it is tapped, like any other.
 */
class WristReceiver : BroadcastReceiver() {
  override fun onReceive(context: Context, intent: Intent) {
    try {
      handle(context, intent)
    } catch (e: Exception) {
      Log.w("WristReceiver", "Not handled: ${intent.action}", e)
    }
  }

  private fun handle(context: Context, intent: Intent) {
    val wrist = Wrist.get(context)
    when (intent.action) {
      ACTION_TICK -> wrist.refresh()
      ACTION_OPEN_ON_PHONE ->
          RemotePhone.open(
              context,
              RemotePhone.taskLink(intent.getStringExtra(EXTRA_COMPANY), intent.getStringExtra(EXTRA_TASK)),
          )
      ACTION_STOP, ACTION_KEEP_GOING -> {
        val now = wrist.now()
        val state = wrist.state(now) as? WristState.Ready ?: return
        val timer =
            state.running.firstOrNull {
              it.companyId == intent.getStringExtra(EXTRA_COMPANY) &&
                  it.taskId == intent.getStringExtra(EXTRA_TASK) &&
                  it.runningSince == intent.getLongExtra(EXTRA_SINCE, -1)
            } ?: return
        if (intent.action == ACTION_STOP) {
          Haptics.play(context, Haptics.Kind.STOP)
          wrist.tap(wrist.taps.stop(state.userId, now, timer))
        } else {
          wrist.tap(wrist.taps.keepGoing(state.userId, now, timer))
        }
      }
    }
  }

  companion object {
    const val ACTION_TICK = "com.invoiceninja.admin.wear.TICK"
    const val ACTION_STOP = "com.invoiceninja.admin.wear.STOP"
    const val ACTION_KEEP_GOING = "com.invoiceninja.admin.wear.KEEP_GOING"
    const val ACTION_OPEN_ON_PHONE = "com.invoiceninja.admin.wear.OPEN_ON_PHONE"
    const val EXTRA_COMPANY = "companyId"
    const val EXTRA_TASK = "taskId"
    const val EXTRA_SINCE = "runningSince"

    fun intent(context: Context, action: String): Intent =
        Intent(action).setClass(context, WristReceiver::class.java)
  }
}
