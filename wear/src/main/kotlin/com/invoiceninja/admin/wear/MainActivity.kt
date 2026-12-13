package com.invoiceninja.admin.wear

import android.Manifest
import android.content.pm.PackageManager
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.runtime.mutableStateOf
import androidx.wear.ambient.AmbientLifecycleObserver
import com.invoiceninja.admin.wear.ui.Ambient
import com.invoiceninja.admin.wear.ui.WristApp

class MainActivity : ComponentActivity() {
  private val ambient = mutableStateOf(Ambient())

  private val ambientCallback =
      object : AmbientLifecycleObserver.AmbientLifecycleCallback {
        override fun onEnterAmbient(ambientDetails: AmbientLifecycleObserver.AmbientDetails) {
          ambient.value = Ambient(on = true, burnIn = ambientDetails.burnInProtectionRequired)
        }

        override fun onExitAmbient() {
          ambient.value = Ambient(on = false)
        }

        override fun onUpdateAmbient() {
          ambient.value = ambient.value.copy(tick = ambient.value.tick + 1)
        }
      }

  override fun onCreate(savedInstanceState: Bundle?) {
    super.onCreate(savedInstanceState)
    // Ambient needs the watch's shared library (the manifest's uses-library);
    // anywhere without it (a phone emulator in a test) the app runs without.
    if (packageManager.hasSystemFeature(PackageManager.FEATURE_WATCH)) {
      lifecycle.addObserver(AmbientLifecycleObserver(this, ambientCallback))
    }
    val wrist = Wrist.get(this)
    setContent { WristApp(wrist, ambient.value) }
    if (checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
      // The running timer's Ongoing Activity, Still on it? and Not recorded.
      requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), ASK_NOTIFICATIONS)
    }
  }

  override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<String>, grantResults: IntArray) {
    super.onRequestPermissionsResult(requestCode, permissions, grantResults)
    if (requestCode == ASK_NOTIFICATIONS) Wrist.get(this).refresh()
  }

  override fun onResume() {
    super.onResume()
    Wrist.get(this).opened()
  }

  companion object {
    private const val ASK_NOTIFICATIONS = 1
  }
}
