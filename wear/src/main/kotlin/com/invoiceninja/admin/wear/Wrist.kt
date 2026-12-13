package com.invoiceninja.admin.wear

import android.content.Context
import android.util.Log
import com.invoiceninja.admin.wear.contract.Decoded
import com.invoiceninja.admin.wear.contract.Projection
import com.invoiceninja.admin.wear.contract.ProjectionCodec
import com.invoiceninja.admin.wear.data.WristStore
import com.invoiceninja.admin.wear.link.PhoneLink
import com.invoiceninja.admin.wear.model.Delivery
import com.invoiceninja.admin.wear.model.PhoneStatus
import com.invoiceninja.admin.wear.model.WristAction
import com.invoiceninja.admin.wear.model.WristModel
import com.invoiceninja.admin.wear.model.WristState
import com.invoiceninja.admin.wear.model.WristTaps
import java.time.ZoneId
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

/** The Data Layer, behind an interface so the tests run without Play services. */
interface Link {
  /** Hands [action]'s command to the Data Layer; false when that failed. */
  suspend fun send(action: WristAction): Boolean

  /** Asks the phone for a fresh projection (D3). */
  suspend fun look()

  suspend fun phoneStatus(): PhoneStatus

  /** The newest `/timer/state` the Data Layer holds, for a watch that missed the event. */
  suspend fun latestState(): String?

  /** Takes back queued copies of commands the watch dropped (another user's). */
  suspend fun forget(ids: List<String>)
}

/** Everything outside the app that shows the state: the tile, complications, notifications. */
fun interface Surfaces {
  fun refresh(wrist: Wrist, state: WristState, now: Long)
}

/**
 * The watch's one coordinator: the phone's projection, drain and replies in;
 * the wrist's taps out, stamped at the tap, kept in order and sent when a
 * phone signed in as the same user is there (docs/watch-apps.md § What each
 * watch must do). Every entry point swallows what it can't read: a bad
 * message never crashes the watch.
 */
class Wrist(
    context: Context,
    val store: WristStore = WristStore(context),
    private val link: Link = PhoneLink(context.applicationContext),
    private val surfaces: Surfaces = Surfaces { _, _, _ -> },
    private val clock: () -> Long = System::currentTimeMillis,
    private val scope: CoroutineScope = CoroutineScope(SupervisorJob() + Dispatchers.IO),
) {
  val context: Context = context.applicationContext
  val taps = WristTaps()
  private val lock = Any()
  private val sending = Mutex()
  private var cachedText: String? = null
  private var cached: Projection? = null

  fun now(): Long = clock()

  /** The last projection, decoded, with names and recents gone after seven days of silence. */
  fun projection(now: Long = clock()): Projection? {
    val text = store.projection ?: return null
    val p =
        synchronized(lock) {
          if (text != cachedText) {
            cached = (ProjectionCodec.decode(text) as? Decoded.Ok)?.projection
            cachedText = text
          }
          cached
        } ?: return null
    if (now - store.lastHeardAt > WristModel.FORGET_AFTER_MS && store.lastHeardAt > 0) {
      // Seven days without the phone: the names and recents go from the
      // watch's storage, not only from the screen.
      val forgotten = ProjectionCodec.forgetNames(text)
      if (forgotten != null && forgotten != text) store.projection = forgotten
      return p.forgetNamesAndRecents()
    }
    return p
  }

  fun state(now: Long = clock()): WristState =
      try {
        WristModel.reduce(
            projection = projection(now),
            tooNew = store.tooNew,
            phone = store.phone,
            actions = store.actions,
            now = now,
            zone = ZoneId.systemDefault(),
            lookingSince = store.lookingSince.takeIf { it > 0 },
        )
      } catch (e: Exception) {
        Log.w(TAG, "State not worked out", e)
        WristState.Looking(stillLooking = false)
      }

  /** A tap on the wrist: kept, shown at once, sent when it can be. */
  fun tap(action: WristAction) = tap(listOf(action))

  fun tap(actions: List<WristAction>) {
    if (actions.isEmpty()) return
    synchronized(lock) { store.actions = store.actions + actions }
    refresh()
    flush()
  }

  /** `/timer/state`: the projection, verbatim. */
  fun onProjection(text: String?) {
    val now = clock()
    when (val decoded = ProjectionCodec.decode(text)) {
      is Decoded.Ok -> {
        val p = decoded.projection
        var dropped: List<String>
        synchronized(lock) {
          val before = store.actions
          val after = WristModel.absorbProjection(before, p, now)
          dropped = (before.map { it.id } - after.map { it.id }.toSet()).filter { id ->
            before.first { it.id == id }.delivery != Delivery.QUEUED
          }
          store.projection = text
          store.tooNew = false
          store.lastHeardAt = now
          store.lookingSince = 0
          store.phone = PhoneStatus.PRESENT
          store.actions = after
          if (!p.signedIn) store.clearForSignOut()
        }
        if (dropped.isNotEmpty()) scope.launch { runCatching { link.forget(dropped) } }
      }
      is Decoded.TooNew -> {
        store.tooNew = true
        store.lastHeardAt = now
      }
      Decoded.Junk -> return
    }
    refresh()
    flush()
  }

  /** `/timer/drain`: the results of the phone's last drain, at once. */
  fun onDrain(text: String?) {
    val drain = ProjectionCodec.decodeDrain(text) ?: return
    synchronized(lock) { store.actions = WristModel.absorbDrain(store.actions, drain) }
    refresh()
  }

  /** `/timer/reply`: the relay's verdict on one command. */
  fun onReply(text: String?) {
    val reply = ProjectionCodec.decodeReply(text) ?: return
    synchronized(lock) { store.actions = WristModel.absorbReply(store.actions, reply) }
    // A `wrongUser` or `notWritten` waits for the next projection, the phone's
    // return or the app opening: never resent from here, or a phone that
    // keeps refusing would be sent the same command in a loop.
    refresh()
  }

  /** Where the phone app is installed (CAPABILITY_CHANGED). */
  fun onPhone(status: PhoneStatus) {
    store.phone = status
    refresh()
    if (status == PhoneStatus.PRESENT) flush()
  }

  fun recheckPhone() {
    scope.launch {
      val status = runCatching { link.phoneStatus() }.getOrDefault(PhoneStatus.UNKNOWN)
      if (status != PhoneStatus.UNKNOWN) onPhone(status)
    }
  }

  /** The app opened: ask for a fresh look, catch up, send what waits. */
  fun opened() {
    val now = clock()
    if (store.projection == null && store.lookingSince == 0L) store.lookingSince = now
    scope.launch {
      try {
        // A look at every open: the phone answers with a fresh projection,
        // and a watch that looks is one the phone counts as alive.
        store.lastLookAt = now
        link.look()
        val status = link.phoneStatus()
        if (status != PhoneStatus.UNKNOWN && !(status == PhoneStatus.NONE && store.projection != null)) {
          store.phone = status
        }
        link.latestState()?.let { latest ->
          val current = projection()
          val incoming = (ProjectionCodec.decode(latest) as? Decoded.Ok)?.projection
          if (incoming != null && (current == null || incoming.writtenAt > current.writtenAt)) onProjection(latest)
        }
      } catch (e: Exception) {
        Log.w(TAG, "Phone not reached", e)
      }
      refresh()
      flush()
    }
  }

  /** Marks the notices posted, so each refused command is said once. */
  fun markNotified(actionIds: Set<String>) {
    if (actionIds.isEmpty()) return
    synchronized(lock) {
      store.actions = store.actions.map { if (it.id in actionIds) it.copy(notified = true) else it }
    }
  }

  fun refresh() {
    try {
      surfaces.refresh(this, state(), clock())
    } catch (e: Exception) {
      Log.w(TAG, "Surfaces not refreshed", e)
    }
  }

  /** Sends every unsent tap of the signed-in user, oldest first. */
  fun flush() {
    scope.launch {
      sending.withLock {
        val p = projection() ?: return@withLock
        if (!p.signedIn || p.userId == null || store.tooNew) return@withLock
        for (action in store.actions.sortedBy { it.at }) {
          if (action.delivery != Delivery.UNSENT || action.userId != p.userId) continue
          val sent =
              try {
                link.send(action)
              } catch (e: Exception) {
                Log.w(TAG, "Command not handed over", e)
                false
              }
          if (!sent) break
          synchronized(lock) {
            store.actions =
                store.actions.map {
                  if (it.id == action.id && it.delivery == Delivery.UNSENT) {
                    it.copy(delivery = Delivery.SENT, sentAt = clock())
                  } else {
                    it
                  }
                }
          }
        }
      }
      refresh()
    }
  }

  companion object {
    private const val TAG = "Wrist"

    @Volatile private var instance: Wrist? = null

    fun get(context: Context): Wrist =
        instance
            ?: synchronized(this) {
              instance
                  ?: Wrist(context.applicationContext, surfaces = com.invoiceninja.admin.wear.notify.WristSurfaces).also {
                    instance = it
                  }
            }

    /** Tests only. */
    fun install(wrist: Wrist?) {
      instance = wrist
    }
  }
}
