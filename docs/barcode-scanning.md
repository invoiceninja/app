# Barcode scanning

Companion to CLAUDE.md § Strict rules (the store-SDK rule) and § Forms. How Add Items scans a
product's barcode with a phone's camera (invoiceninja/invoiceninja#2579). The Dart side is
`lib/data/services/barcode_scanner.dart` and the picker's `_scanBarcode`
(`lib/ui/features/billing_shared/line_item_picker/line_item_picker_body.dart`); the tests are
`test/ui/features/billing_shared/line_item_picker_scan_test.dart` and
`test/data/services/barcode_scanner_test.dart`.

## A scan is a search, as a handheld scanner's typing is

Invoice Ninja has no barcode field: people keep the code in the product key or a product custom
field, and a handheld scanner already works by typing it into the Item cell. So the camera does
the same: the code goes into the picker's filter, which searches the key, the notes and all four
custom fields. Nothing about products, their fields or the server changes.

## Only one exact match is ticked

The product whose key or custom field *is* the code (trimmed, any case) is ticked, so a scan
followed by Add adds it. A code that is only part of a field, or that names several products,
leaves the search showing for the user to pick; one that names none shows the picker's
`Create "<code>"` row, which makes the product with the code as its key. The match waits while the
rows are for another search, since the server's answer can still bring the product, and a filter
changed to anything else drops it. A second scan of the same product doesn't add it twice.

## The scanner is the platform's own, so there is no camera code in the app

| Platform | Scanner | Where |
|---|---|---|
| iOS 16+ | VisionKit `DataScannerViewController`, full screen with Cancel, closed on the first code | `AppDelegate.swift` `BarcodeScanner` |
| Android, store builds | Play Services' code scanner (`play-services-code-scanner`), its own screen; the app asks for no camera permission | `packages/store_services/android` `BarcodeScannerPlugin` |
| F-Droid, iOS 15, a phone without Play Services, desktop, web | none | the button hides |

One channel, `invoice_ninja/barcode_scanner`: `isAvailable` → bool; `scan {title}` → the code,
or null for a cancel. Errors carry a code only (`no_camera`, `busy`, `failed`) — **never what was
scanned**. On iOS a first scan asks for the camera; refused, it says to allow it in Settings. The
camera's purpose string in `Info.plist` names barcodes.

## The code scanner lives only in `packages/store_services/android`

Like ML Kit it is non-free, so it is declared in that `build.gradle` only and deleted with the
folder before F-Droid's scan; `store_sdk_boundary_test` fails it anywhere else
(`docs/fdroid.md`). The FOSS twin has no plugin, so the channel ends in a
`MissingPluginException`, read as "no scanner".

## The code scanner's module is fetched at install, and what it reaches by name is kept by our own rules

**Install-time module.** The scanner's screen is a Play Services module (`barcode_ui`), downloaded on first use; a scan before it arrives fails with "Waiting for the Barcode UI module to be downloaded". `packages/store_services/android/src/main/AndroidManifest.xml` declares `com.google.mlkit.vision.DEPENDENCIES` = `barcode_ui`, so Play Services fetches it when the app is installed. ML Kit reads that key as one comma list. No other library in the store graph declares it today (receipt OCR uses the bundled text-recognition model), so a library that adds one later fails the manifest merge instead of being silently dropped: list both values there, comma-separated, with `tools:replace="android:value"`.

**R8.** `play-services-code-scanner` 16.1.0 ships no consumer rules, and until 5.1.44 Stripe Terminal's blanket `com.google.android.gms.**` keep hid that (`docs/android-code-shrinking.md`). Read from its `classes.jar` (`javap`), it reaches three things by name: the delegate activity its manifest declares, which launches `com.google.android.gms.mlkit.ACTION_SCAN_BARCODE`; the result, a SafeParcelable read back from the `extra_barcode_result` bytes through its `CREATOR`; and ML Kit's `ComponentRegistrar`s, created from manifest meta-data names. Play Services' and Firebase's own rules keep the last two. `packages/store_services/android/consumer-rules.pro` keeps all three anyway, narrowly, so the scanner doesn't depend on another library's rules. The module check, the download request and the telemetry are direct calls and Binder IPC, so R8 is free to rename them.
