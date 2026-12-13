package com.invoiceninja.admin.homewidgets

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

/**
 * The store build's Wear listener (`packages/store_services`, `WearRelay.kt`)
 * hands the app what came from the watch: a command, a look, or a change in
 * whether a watch app is installed (docs/watch-apps.md). NOT exported and no
 * intent filter: only an explicit broadcast from this app's own process
 * reaches it, so the watch's commands stay as unforgeable as a widget's.
 */
class WatchCommandReceiver : BroadcastReceiver() {
  override fun onReceive(context: Context, intent: Intent) {
    val app = context.applicationContext
    val pending = goAsync()
    HomeWidgets.worker.execute {
      try {
        when (intent.action) {
          WatchRelay.ACTION_COMMAND ->
              WatchRelay.accept(
                  app,
                  intent.getStringExtra(WatchRelay.EXTRA_PAYLOAD),
                  intent.getStringExtra(WatchRelay.EXTRA_NODE),
              )
          WatchRelay.ACTION_LOOK -> WatchRelay.look(app)
          WatchRelay.ACTION_CHANGED ->
              WatchRelay.changed(app, intent.getBooleanExtra(WatchRelay.EXTRA_INSTALLED, false))
        }
      } finally {
        pending.finish()
      }
    }
  }
}
