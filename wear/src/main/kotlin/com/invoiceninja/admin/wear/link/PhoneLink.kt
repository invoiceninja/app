package com.invoiceninja.admin.wear.link

import android.content.Context
import android.net.Uri
import com.google.android.gms.wearable.CapabilityClient
import com.google.android.gms.wearable.PutDataRequest
import com.google.android.gms.wearable.Wearable
import com.invoiceninja.admin.wear.Link
import com.invoiceninja.admin.wear.contract.Decoded
import com.invoiceninja.admin.wear.contract.ProjectionCodec
import com.invoiceninja.admin.wear.model.PhoneStatus
import com.invoiceninja.admin.wear.model.WristAction
import kotlinx.coroutines.tasks.await
import kotlinx.coroutines.withTimeoutOrNull

/**
 * The Data Layer paths of docs/watch-apps.md § The Wear OS relay lives in
 * the store build, from the watch's side. The phone app's listener is
 * `WearListener` in packages/store_services.
 */
object WearPaths {
  const val STATE = "/timer/state"
  const val COMMAND = "/timer/cmd"
  const val COMMAND_PREFIX = "/timer/cmd/"
  const val LOOK = "/timer/look"
  const val REPLY = "/timer/reply"
  const val DRAIN = "/timer/drain"
  const val PHONE_CAPABILITY = "invoice_ninja_phone"
  const val WATCH_CAPABILITY = "invoice_ninja_watch"

  /** What a changed DataItem on [path] is, for the listener. */
  enum class Item { STATE, DRAIN, IGNORE }

  fun item(path: String?): Item =
      when (path) {
        STATE -> Item.STATE
        DRAIN -> Item.DRAIN
        else -> Item.IGNORE
      }

  /** [bytes] as text, or null for nothing, too much or not UTF-8. */
  fun text(bytes: ByteArray?, max: Int): String? {
    if (bytes == null || bytes.isEmpty() || bytes.size > max) return null
    return try {
      Charsets.UTF_8.newDecoder().decode(java.nio.ByteBuffer.wrap(bytes)).toString()
    } catch (e: java.nio.charset.CharacterCodingException) {
      null
    }
  }
}

/**
 * A command goes out twice, and the phone takes it once (its relay
 * remembers ids): as an urgent DataItem `/timer/cmd/<id>`, which the Data
 * Layer keeps and delivers whenever the phone is next connected, even after
 * this app dies; and as a message when the phone is reachable now, for the
 * verdict at once. The phone deletes the DataItem once it has handed it
 * over; a second copy is answered `queued` as a duplicate.
 */
class PhoneLink(private val context: Context) : Link {
  override suspend fun send(action: WristAction): Boolean {
    val bytes = action.payload.toByteArray(Charsets.UTF_8)
    val request = PutDataRequest.create(WearPaths.COMMAND_PREFIX + action.id).setData(bytes).setUrgent()
    withTimeoutOrNull(TIMEOUT_MS) { Wearable.getDataClient(context).putDataItem(request).await() }
        ?: return false
    val node = reachablePhone() ?: return true
    runCatching {
      withTimeoutOrNull(TIMEOUT_MS) {
        Wearable.getMessageClient(context).sendMessage(node, WearPaths.COMMAND, bytes).await()
      }
    }
    return true
  }

  override suspend fun look() {
    val node = reachablePhone() ?: return
    withTimeoutOrNull(TIMEOUT_MS) {
      Wearable.getMessageClient(context).sendMessage(node, WearPaths.LOOK, ByteArray(0)).await()
    }
  }

  override suspend fun phoneStatus(): PhoneStatus {
    val withApp =
        withTimeoutOrNull(TIMEOUT_MS) {
          Wearable.getCapabilityClient(context)
              .getCapability(WearPaths.PHONE_CAPABILITY, CapabilityClient.FILTER_ALL)
              .await()
              .nodes
        } ?: return PhoneStatus.UNKNOWN
    if (withApp.isNotEmpty()) return PhoneStatus.PRESENT
    val connected =
        withTimeoutOrNull(TIMEOUT_MS) { Wearable.getNodeClient(context).connectedNodes.await() }
            ?: return PhoneStatus.UNKNOWN
    return if (connected.isEmpty()) PhoneStatus.NONE else PhoneStatus.NO_APP
  }

  override suspend fun latestState(): String? {
    val uri = Uri.Builder().scheme("wear").path(WearPaths.STATE).build()
    val buffer =
        withTimeoutOrNull(TIMEOUT_MS) {
          Wearable.getDataClient(context).getDataItems(uri).await()
        } ?: return null
    try {
      var best: String? = null
      var bestAt = Long.MIN_VALUE
      for (item in buffer) {
        val text = WearPaths.text(item.data, com.invoiceninja.admin.wear.contract.STATE_MAX_BYTES) ?: continue
        val at = (ProjectionCodec.decode(text) as? Decoded.Ok)?.projection?.writtenAt ?: continue
        if (at > bestAt) {
          best = text
          bestAt = at
        }
      }
      return best
    } finally {
      buffer.release()
    }
  }

  override suspend fun forget(ids: List<String>) {
    val data = Wearable.getDataClient(context)
    for (id in ids) {
      val uri = Uri.Builder().scheme("wear").path(WearPaths.COMMAND_PREFIX + id).build()
      withTimeoutOrNull(TIMEOUT_MS) { data.deleteDataItems(uri).await() }
    }
  }

  /** The nearest phone with Invoice Ninja that is reachable now. */
  private suspend fun reachablePhone(): String? {
    val nodes =
        withTimeoutOrNull(TIMEOUT_MS) {
          Wearable.getCapabilityClient(context)
              .getCapability(WearPaths.PHONE_CAPABILITY, CapabilityClient.FILTER_REACHABLE)
              .await()
              .nodes
        } ?: return null
    return (nodes.firstOrNull { it.isNearby } ?: nodes.firstOrNull())?.id
  }


  companion object {
    private const val TIMEOUT_MS = 5_000L
  }
}
