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
