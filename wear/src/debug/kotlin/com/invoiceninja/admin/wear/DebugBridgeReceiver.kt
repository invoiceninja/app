package com.invoiceninja.admin.wear

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.util.Base64
import android.util.Log

/**
 * Debug builds only (src/debug): stands in for the phone on an emulator with
 * no phone paired, so every state can be driven by hand.
 *
 *   adb shell am broadcast -n com.invoiceninja.admin/com.invoiceninja.admin.wear.DebugBridgeReceiver \
 *     --es state64 "$(base64 < test/fixtures/home_widgets/v1_watch.json)"
 *   ... --es reply64 / --es drain64 for a verdict or a drain's reply; --ez dump true logs the taps.
 *
 * The taps the watch makes are logged under "WristDebug" (they can't reach a
 * phone that isn't there, so they stay "Waiting for phone").
 */
class DebugBridgeReceiver : BroadcastReceiver() {
  override fun onReceive(context: Context, intent: Intent) {
    val wrist = Wrist.get(context)
    intent.getStringExtra("state64")?.let { wrist.onProjection(decode(it)) }
    intent.getStringExtra("reply64")?.let { wrist.onReply(decode(it)) }
    intent.getStringExtra("drain64")?.let { wrist.onDrain(decode(it)) }
    if (intent.getBooleanExtra("dump", false)) {
      for (a in wrist.store.actions) Log.i("WristDebug", "${a.delivery} ${a.payload}")
    }
    if (intent.getBooleanExtra("reset", false)) {
      context.getSharedPreferences(com.invoiceninja.admin.wear.data.WristStore.FILE, 0).edit().clear().commit()
      wrist.refresh()
    }
  }

  private fun decode(text: String): String = String(Base64.decode(text, Base64.DEFAULT), Charsets.UTF_8)
}
