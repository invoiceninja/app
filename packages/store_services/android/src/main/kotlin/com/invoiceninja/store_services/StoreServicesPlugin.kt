package com.invoiceninja.store_services

import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding

/**
 * The one Android plugin class store_services can declare (pubspec
 * `pluginClass`), hosting its four channels: receipt OCR
 * (`ReceiptOcrPlugin`), and passkeys (`PasskeysPlugin`), Stripe Terminal's
 * device check and permissions (`StripeTerminalPlugin`) and the barcode
 * scanner (`BarcodeScannerPlugin`), which also need the activity. The Wear
 * OS relay (`WearRelay.kt`) is a listener service and a receiver, not a
 * channel.
 */
class StoreServicesPlugin : FlutterPlugin, ActivityAware {
  private val receiptOcr = ReceiptOcrPlugin()
  private val passkeys = PasskeysPlugin()
  private val stripeTerminal = StripeTerminalPlugin()
  private val barcodeScanner = BarcodeScannerPlugin()

  override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
    receiptOcr.onAttachedToEngine(binding)
    passkeys.onAttachedToEngine(binding)
    stripeTerminal.onAttachedToEngine(binding)
    barcodeScanner.onAttachedToEngine(binding)
    // Whether a Wear OS app is installed, for the app's `timer.watch`
    // (docs/watch-apps.md): a watch paired or an app installed while the
    // phone app wasn't running.
    WearRelayReceiver.refreshCapability(binding.applicationContext)
  }

  override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
    receiptOcr.onDetachedFromEngine(binding)
    passkeys.onDetachedFromEngine(binding)
    stripeTerminal.onDetachedFromEngine(binding)
    barcodeScanner.onDetachedFromEngine(binding)
  }

  override fun onAttachedToActivity(binding: ActivityPluginBinding) {
    passkeys.onAttachedToActivity(binding)
    stripeTerminal.onAttachedToActivity(binding)
    barcodeScanner.onAttachedToActivity(binding)
  }

  override fun onDetachedFromActivityForConfigChanges() {
    passkeys.onDetachedFromActivityForConfigChanges()
    stripeTerminal.onDetachedFromActivityForConfigChanges()
    barcodeScanner.onDetachedFromActivityForConfigChanges()
  }

  override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) {
    passkeys.onReattachedToActivityForConfigChanges(binding)
    stripeTerminal.onReattachedToActivityForConfigChanges(binding)
    barcodeScanner.onReattachedToActivityForConfigChanges(binding)
  }

  override fun onDetachedFromActivity() {
    passkeys.onDetachedFromActivity()
    stripeTerminal.onDetachedFromActivity()
    barcodeScanner.onDetachedFromActivity()
  }
}
