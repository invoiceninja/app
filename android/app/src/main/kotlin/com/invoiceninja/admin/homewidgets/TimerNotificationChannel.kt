package com.invoiceninja.admin.homewidgets

import android.Manifest
import android.app.Activity
import android.app.StatusBarManager
import android.content.ComponentName
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.drawable.Icon
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import com.invoiceninja.admin.R
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * `invoice_ninja/timer_notification` (`TimerNotificationBridge` in Dart):
 * what Device Settings and the first timer start need to say about the timer
 * notification — whether Android lets it show, whether it is a Live Update,
 * whether the user swiped it away — and the system's permission prompt and
 * settings pages; and whether the Quick Settings tile is added, with
 * Android 13's dialog that adds it. Activity-scoped: the prompts need one.
 */
class TimerNotificationChannel(private val activity: Activity, messenger: BinaryMessenger) {
  private val channel = MethodChannel(messenger, CHANNEL)
  private val main = Handler(Looper.getMainLooper())
  private var pendingPermission: MethodChannel.Result? = null

  init {
    channel.setMethodCallHandler { call, result ->
      when (call.method) {
        "state" -> {
          val app = activity.applicationContext
          HomeWidgets.worker.execute {
            val state =
                runCatching {
                      mapOf(
                          "permitted" to TimerNotifications.permitted(app),
                          "promoted" to TimerNotifications.promoted(app),
                          "hidden" to TimerNotifications.hidden(app),
                      )
                    }
                    .getOrNull()
            main.post { result.success(state) }
          }
        }
        "tile" -> {
          val app = activity.applicationContext
          HomeWidgets.worker.execute {
            val state =
                runCatching { mapOf("added" to WidgetStore.tileAdded(app), "canRequest" to (Build.VERSION.SDK_INT >= 33)) }
                    .getOrNull()
            main.post { result.success(state) }
          }
        }
        "requestAddTile" -> requestAddTile(result)
        "requestPermission" -> requestPermission(result)
        "openSettings" -> {
          result.success(openSettings(call.argument<String>("page") ?: ""))
        }
        else -> result.notImplemented()
      }
    }
  }

  private fun requestPermission(result: MethodChannel.Result) {
    if (Build.VERSION.SDK_INT < 33 ||
        activity.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED) {
      result.success(TimerNotifications.permitted(activity))
      return
    }
    pendingPermission?.success(false)
    pendingPermission = result
    activity.requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), REQUEST_CODE)
  }

  /**
   * Android 13's "Add tile" dialog for the Quick Settings tile. Answers
   * `added` (added now or already), `notAdded` (the user said no) or
   * `refused` (the system wouldn't ask: too soon after a no, the app not in
   * front, below Android 13), for Device Settings to show the steps by hand.
   */
  private fun requestAddTile(result: MethodChannel.Result) {
    if (Build.VERSION.SDK_INT < 33) {
      result.success("refused")
      return
    }
    val manager = activity.getSystemService(StatusBarManager::class.java)
    if (manager == null) {
      result.success("refused")
      return
    }
    val app = activity.applicationContext
    var answered = false
    fun answer(value: String) {
      main.post {
        if (answered) return@post
        answered = true
        result.success(value)
      }
    }
    try {
      manager.requestAddTileService(
          ComponentName(app, TimerQuickSettingsTile::class.java),
          app.getString(R.string.tile_task_timer),
          Icon.createWithResource(app, R.drawable.ic_tile_ninja_doze),
          { it.run() },
      ) { code ->
        when (code) {
          StatusBarManager.TILE_ADD_REQUEST_RESULT_TILE_ADDED,
          StatusBarManager.TILE_ADD_REQUEST_RESULT_TILE_ALREADY_ADDED -> {
            HomeWidgets.worker.execute {
              runCatching { if (WidgetStore.setTileAdded(app, true)) HomeWidgetsChannel.active?.notifyWidgetsChanged() }
            }
            answer("added")
          }
          StatusBarManager.TILE_ADD_REQUEST_RESULT_TILE_NOT_ADDED -> answer("notAdded")
          else -> answer("refused")
        }
      }
    } catch (e: Exception) {
      answer("refused")
    }
  }

  /** From [Activity.onRequestPermissionsResult]; whether it was ours. */
  fun onPermissionResult(requestCode: Int, grantResults: IntArray): Boolean {
    if (requestCode != REQUEST_CODE) return false
    val granted = grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED
    pendingPermission?.success(granted)
    pendingPermission = null
    if (granted) {
      // Whatever is running shows now, not at the next snapshot.
      val app = activity.applicationContext
      HomeWidgets.worker.execute { TimerNotifications.update(app) }
    }
    return true
  }

  /** The app's notification page, or Android 16's Live Updates switch ("promotion"). */
  private fun openSettings(page: String): Boolean {
    val intent =
        if (page == "promotion" && Build.VERSION.SDK_INT >= 36) {
          Intent(Settings.ACTION_APP_NOTIFICATION_PROMOTION_SETTINGS)
        } else {
          Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
        }
    intent.putExtra(Settings.EXTRA_APP_PACKAGE, activity.packageName)
    return try {
      activity.startActivity(intent)
      true
    } catch (e: android.content.ActivityNotFoundException) {
      false
    }
  }

  fun dispose() {
    channel.setMethodCallHandler(null)
    pendingPermission?.success(false)
    pendingPermission = null
  }

  companion object {
    /** Same name as `TimerNotificationBridge.kChannelName`. */
    const val CHANNEL = "invoice_ninja/timer_notification"

    private const val REQUEST_CODE = 7360
  }
}
