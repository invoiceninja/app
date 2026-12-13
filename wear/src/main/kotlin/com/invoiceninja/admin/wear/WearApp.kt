package com.invoiceninja.admin.wear

import android.app.Application
import android.util.Log
import androidx.wear.phone.interactions.notifications.BridgingConfig
import androidx.wear.phone.interactions.notifications.BridgingManager

class WearApp : Application() {
  override fun onCreate() {
    super.onCreate()
    // D9: the watch posts its own running timer (an Ongoing Activity), so the
    // phone app's timer notification is not bridged here as a second one. The
    // phone app's notifications are all its timer's.
    try {
      BridgingManager.fromContext(this).setConfig(BridgingConfig.Builder(this, false).build())
    } catch (e: Exception) {
      Log.w("WearApp", "Bridging not turned off", e)
    }
  }
}
