package com.invoiceninja.admin.homewidgets

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * `invoice_ninja/timer_notification` (`TimerNotificationBridge` in Dart):
 * what Device Settings and the first timer start need to say about the timer
 * notification — whether Android lets it show, whether it is a Live Update,
 * whether the user swiped it away — and the system's permission prompt and
 * settings pages. Activity-scoped: the prompt needs one.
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
