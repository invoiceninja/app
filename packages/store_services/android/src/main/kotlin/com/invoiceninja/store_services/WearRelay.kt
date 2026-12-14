package com.invoiceninja.store_services

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.util.Log
import com.google.android.gms.common.ConnectionResult
import com.google.android.gms.common.GoogleApiAvailability
import com.google.android.gms.wearable.CapabilityClient
import com.google.android.gms.wearable.CapabilityInfo
import com.google.android.gms.wearable.DataEventBuffer
import com.google.android.gms.wearable.DataEvent
import com.google.android.gms.wearable.MessageEvent
import com.google.android.gms.wearable.PutDataRequest
import com.google.android.gms.wearable.Wearable
import com.google.android.gms.wearable.WearableListenerService

/**
 * The store build's Wear OS Data Layer relay (docs/watch-apps.md): the only
 * code that touches Play services' Wearable API, so it lives here and the
 * F-Droid build (which swaps this package for its FOSS twin) has none. It
 * moves bytes and nothing else: every check, file and drain is the app's
 * (`WatchRelay` in the app module), reached by explicit broadcasts by
 * component in both directions.
 *
 * Paths (the Wear app uses the same package name and signing key, which is
 * what lets the Data Layer connect them):
 * - `/timer/state` (DataItem, phone → watch, urgent): the projection.
 * - `/timer/cmd` (message, watch → phone): a command, when connected.
 * - `/timer/cmd/<id>` (DataItem, watch → phone): a command queued while away,
 *   delivered on reconnect; deleted once handed over.
 * - `/timer/look` (message, watch → phone): asks for a fresh look (D3).
 * - `/timer/reply` (message, phone → the sending watch): the verdict.
 * - `/timer/drain` (DataItem, phone → watch, urgent): the last drain's reply.
 * - Capabilities: the phone app declares `invoice_ninja_phone`
 *   (`res/values/wear.xml`), the watch app `invoice_ninja_watch`.
 */
object WearPaths {
  const val STATE = "/timer/state"
  const val COMMAND = "/timer/cmd"
  const val COMMAND_PREFIX = "/timer/cmd/"
  const val LOOK = "/timer/look"
  const val REPLY = "/timer/reply"
  const val DRAIN = "/timer/drain"
  const val WATCH_CAPABILITY = "invoice_ninja_watch"

  /** The app module's receiver and its actions (`WatchRelay` there). */
  const val APP_RECEIVER = "com.invoiceninja.admin.homewidgets.WatchCommandReceiver"
  const val ACTION_PUBLISH = "com.invoiceninja.admin.watch.PUBLISH"
  const val ACTION_REPLY = "com.invoiceninja.admin.watch.REPLY"
  const val ACTION_COMMAND = "com.invoiceninja.admin.watch.COMMAND"
  const val ACTION_LOOK = "com.invoiceninja.admin.watch.LOOK"
  const val ACTION_CHANGED = "com.invoiceninja.admin.watch.CHANGED"
  const val EXTRA_PAYLOAD = "payload"
  const val EXTRA_NODE = "node"
  const val EXTRA_INSTALLED = "installed"

  /** A message's or DataItem's bytes larger than this are dropped unread. */
  const val MAX_BYTES = 16 * 1024

  enum class Route { COMMAND, LOOK, IGNORE }

  /** What a message on [path] is. Pure, for `WearPathsTest`. */
  fun message(path: String?): Route =
      when (path) {
        COMMAND -> Route.COMMAND
        LOOK -> Route.LOOK
        else -> Route.IGNORE
      }

  /** Whether a changed DataItem on [path] is a command queued while away. */
  fun isQueuedCommand(path: String?): Boolean {
    if (path == null || !path.startsWith(COMMAND_PREFIX)) return false
    val id = path.removePrefix(COMMAND_PREFIX)
    return id.matches(Regex("^[A-Za-z0-9-]{1,64}$"))
  }

  /**
   * [bytes] as the UTF-8 text handed to the app, or null for nothing, too
   * much, or not text. The app's check does the rest.
   */
  fun payload(bytes: ByteArray?): String? {
    if (bytes == null || bytes.isEmpty() || bytes.size > MAX_BYTES) return null
    return try {
      val decoder = Charsets.UTF_8.newDecoder()
      decoder.decode(java.nio.ByteBuffer.wrap(bytes)).toString()
    } catch (e: java.nio.charset.CharacterCodingException) {
      null
    }
  }
}

/** Hands what came from the watch to the app module, by component. */
private fun toApp(context: Context, action: String, extras: Intent.() -> Unit = {}) {
  context.sendBroadcast(
      Intent(action).setClassName(context.packageName, WearPaths.APP_RECEIVER).apply(extras))
}

/**
 * Bound by Play services for the watch's messages, its queued commands and
 * a change in where the watch app is installed — also when the phone app
 * isn't running, which is a way the app starts with no activity
 * (`tools/check_android_launch.sh` can't reach it: it needs a paired watch).
 */
class WearListener : WearableListenerService() {
  override fun onMessageReceived(event: MessageEvent) {
    when (WearPaths.message(event.path)) {
      WearPaths.Route.COMMAND -> {
        // Unreadable bytes are still handed over (as nothing) so the watch
        // hears the app's "malformed" rather than silence.
        val payload = WearPaths.payload(event.data) ?: ""
        toApp(this, WearPaths.ACTION_COMMAND) {
          putExtra(WearPaths.EXTRA_PAYLOAD, payload)
          putExtra(WearPaths.EXTRA_NODE, event.sourceNodeId)
        }
      }
      WearPaths.Route.LOOK -> toApp(this, WearPaths.ACTION_LOOK)
      WearPaths.Route.IGNORE -> {}
    }
  }

  override fun onDataChanged(events: DataEventBuffer) {
    val handed = mutableListOf<Uri>()
    for (event in events) {
      if (event.type != DataEvent.TYPE_CHANGED) continue
      val item = event.dataItem
      if (!WearPaths.isQueuedCommand(item.uri.path)) continue
      toApp(this, WearPaths.ACTION_COMMAND) {
        putExtra(WearPaths.EXTRA_PAYLOAD, WearPaths.payload(item.data) ?: "")
        putExtra(WearPaths.EXTRA_NODE, item.uri.host)
      }
      handed += item.uri
    }
    events.release()
    // Handed over: the app owns it now (its file), and the relay remembers
    // the id, so a copy delivered again is a duplicate, never a second stop.
    val data = Wearable.getDataClient(this)
    for (uri in handed) data.deleteDataItems(uri)
  }

  override fun onCapabilityChanged(info: CapabilityInfo) {
    if (info.name != WearPaths.WATCH_CAPABILITY) return
    toApp(this, WearPaths.ACTION_CHANGED) {
      putExtra(WearPaths.EXTRA_INSTALLED, info.nodes.isNotEmpty())
    }
  }
}

/**
 * The app's sends: the projection and the drain's reply as urgent DataItems
 * (kept by the Data Layer for a watch that is away), a verdict as a message.
 * NOT exported; the app module sends to it by component.
 */
class WearRelayReceiver : BroadcastReceiver() {
  override fun onReceive(context: Context, intent: Intent) {
    val payload = intent.getStringExtra(WearPaths.EXTRA_PAYLOAD) ?: return
    val bytes = payload.toByteArray(Charsets.UTF_8)
    val app = context.applicationContext
    try {
      when (intent.action) {
        WearPaths.ACTION_PUBLISH -> put(app, WearPaths.STATE, bytes)
        WearPaths.ACTION_REPLY -> {
          val node = intent.getStringExtra(WearPaths.EXTRA_NODE)
          if (node != null) {
            Wearable.getMessageClient(app).sendMessage(node, WearPaths.REPLY, bytes)
          } else {
            put(app, WearPaths.DRAIN, bytes)
          }
        }
      }
    } catch (e: Exception) {
      // No Play services, or no watch: nothing to send to.
      Log.w(TAG, "Wear relay send failed", e)
    }
  }

  private fun put(context: Context, path: String, bytes: ByteArray) {
    val request = PutDataRequest.create(path).setData(bytes).setUrgent()
    Wearable.getDataClient(context).putDataItem(request)
  }

  companion object {
    private const val TAG = "WearRelay"

    /**
     * Whether the watch app is installed on any paired watch, told to the
     * app (`timer.watch`). At every engine start: a watch paired or an app
     * installed while the phone app wasn't running.
     */
    fun refreshCapability(context: Context) {
      val app = context.applicationContext
      try {
        // Runs at every engine start, so never on a device whose Play
        // services is missing, disabled or out of date: asking there can
        // post the system's "update Google Play services" notification.
        if (GoogleApiAvailability.getInstance().isGooglePlayServicesAvailable(app) !=
            ConnectionResult.SUCCESS) {
          return
        }
        Wearable.getCapabilityClient(app)
            .getCapability(WearPaths.WATCH_CAPABILITY, CapabilityClient.FILTER_ALL)
            .addOnSuccessListener { info ->
              toApp(app, WearPaths.ACTION_CHANGED) {
                putExtra(WearPaths.EXTRA_INSTALLED, info.nodes.isNotEmpty())
              }
            }
      } catch (e: Exception) {
        Log.w(TAG, "Wear capability not read", e)
      }
    }
  }
}
