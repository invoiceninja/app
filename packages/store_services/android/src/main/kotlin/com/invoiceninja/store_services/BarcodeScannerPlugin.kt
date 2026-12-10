package com.invoiceninja.store_services

import android.app.Activity
import android.content.Context
import com.google.android.gms.common.ConnectionResult
import com.google.android.gms.common.GoogleApiAvailability
import com.google.mlkit.vision.barcode.common.Barcode
import com.google.mlkit.vision.codescanner.GmsBarcodeScannerOptions
import com.google.mlkit.vision.codescanner.GmsBarcodeScanning
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * The Android half of `invoice_ninja/barcode_scanner` (`BarcodeScanner`,
 * docs/barcode-scanning.md), on Google's code scanner: Play Services shows
 * its own camera screen and hands back only the code, so the app asks for no
 * camera permission. Store builds only: Play Services is non-free, so the
 * F-Droid build has no such plugin and the scan button hides itself.
 *
 * `isAvailable` → bool; `scan` → the code, or null when the user backs out.
 * Errors carry a code only (`no_activity`, `failed`), never what was scanned.
 */
class BarcodeScannerPlugin : FlutterPlugin, ActivityAware, MethodChannel.MethodCallHandler {
  private var channel: MethodChannel? = null
  private var context: Context? = null
  private var activity: Activity? = null

  override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
    context = binding.applicationContext
    channel = MethodChannel(binding.binaryMessenger, CHANNEL).also {
      it.setMethodCallHandler(this)
    }
  }

  override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
    channel?.setMethodCallHandler(null)
    channel = null
    context = null
  }

  override fun onAttachedToActivity(binding: ActivityPluginBinding) {
    activity = binding.activity
  }

  override fun onDetachedFromActivityForConfigChanges() {
    activity = null
  }

  override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) {
    activity = binding.activity
  }

  override fun onDetachedFromActivity() {
    activity = null
  }

  override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
    when (call.method) {
      // A phone without Play Services (Huawei, a de-Googled ROM) has no
      // scanner to open.
      "isAvailable" -> {
        val ctx = context
        result.success(
          ctx != null &&
            GoogleApiAvailability.getInstance()
              .isGooglePlayServicesAvailable(ctx) == ConnectionResult.SUCCESS,
        )
      }
      "scan" -> scan(result)
      else -> result.notImplemented()
    }
  }

  private fun scan(result: MethodChannel.Result) {
    val act = activity ?: return result.error("no_activity", null, null)
    val options = GmsBarcodeScannerOptions.Builder()
      .setBarcodeFormats(Barcode.FORMAT_ALL_FORMATS)
      .enableAutoZoom()
      .build()
    // Each listener answers once: a task ends in exactly one of the three.
    try {
      GmsBarcodeScanning.getClient(act, options)
        .startScan()
        .addOnSuccessListener { result.success(it.rawValue) }
        .addOnCanceledListener { result.success(null) }
        .addOnFailureListener { result.error("failed", null, null) }
    } catch (e: Throwable) {
      result.error("failed", null, null)
    }
  }

  private companion object {
    const val CHANNEL = "invoice_ninja/barcode_scanner"
  }
}
