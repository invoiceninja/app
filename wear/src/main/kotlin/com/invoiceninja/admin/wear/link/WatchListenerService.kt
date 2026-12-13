package com.invoiceninja.admin.wear.link

import android.util.Log
import com.google.android.gms.wearable.CapabilityInfo
import com.google.android.gms.wearable.DataEvent
import com.google.android.gms.wearable.DataEventBuffer
import com.google.android.gms.wearable.MessageEvent
import com.google.android.gms.wearable.WearableListenerService
import com.invoiceninja.admin.wear.Wrist
import com.invoiceninja.admin.wear.contract.STATE_MAX_BYTES
import com.invoiceninja.admin.wear.model.PhoneStatus

/**
 * Bound by Play services for what the phone sends: the projection and the
 * drain's reply (DataItems), a verdict (message), and whether the phone app
 * is installed. Also when this app isn't running, so the tile, the
 * complications and the notifications follow the phone. Nothing here
 * throws: a malformed or old message is dropped (crash safety first).
 */
class WatchListenerService : WearableListenerService() {
  override fun onDataChanged(events: DataEventBuffer) {
    val items = mutableListOf<Pair<WearPaths.Item, String?>>()
    try {
      for (event in events) {
        if (event.type != DataEvent.TYPE_CHANGED) continue
        val item = event.dataItem
        val kind = WearPaths.item(item.uri.path)
        if (kind == WearPaths.Item.IGNORE) continue
        items += kind to WearPaths.text(item.data, STATE_MAX_BYTES)
      }
    } catch (e: Exception) {
      Log.w(TAG, "Data not read", e)
    } finally {
      events.release()
    }
    val wrist = Wrist.get(this)
    for ((kind, text) in items) {
      try {
        when (kind) {
          WearPaths.Item.STATE -> wrist.onProjection(text)
          WearPaths.Item.DRAIN -> wrist.onDrain(text)
          WearPaths.Item.IGNORE -> {}
        }
      } catch (e: Exception) {
        Log.w(TAG, "Phone data not applied", e)
      }
    }
  }

  override fun onMessageReceived(event: MessageEvent) {
    try {
      if (event.path == WearPaths.REPLY) {
        Wrist.get(this).onReply(WearPaths.text(event.data, STATE_MAX_BYTES))
      }
    } catch (e: Exception) {
      Log.w(TAG, "Reply not applied", e)
    }
  }

  override fun onCapabilityChanged(info: CapabilityInfo) {
    try {
      if (info.name != WearPaths.PHONE_CAPABILITY) return
      // None reachable: out of range, or the app gone? Ask which.
      val wrist = Wrist.get(this)
      if (info.nodes.isEmpty()) wrist.recheckPhone() else wrist.onPhone(PhoneStatus.PRESENT)
    } catch (e: Exception) {
      Log.w(TAG, "Capability not applied", e)
    }
  }

  companion object {
    private const val TAG = "WatchListener"
  }
}
