# Mileage: vehicles, rates and distance by road

Companion to CLAUDE.md § Forms (its Mileage rule). How the
Mileage dialog on the expense form charges a trip: the user's vehicles and the rates they
charge, where trips start, Trip to client, and Get distance, which asks Apple Maps for the
distance by road on Apple devices only. The domain is `lib/domain/expenses/mileage.dart` and
`mileage_rates.dart`; the dialog is `lib/ui/features/expenses/widgets/edit/mileage_dialog.dart`;
the vehicles list (Expense Settings' Mileage card, and the dialog's Vehicles) is
`lib/ui/features/expenses/widgets/mileage/mileage_vehicles_section.dart` over
`MileageVehiclesController`; the channel is `lib/data/services/road_distance.dart` and
`ios/Runner/MileageDistance.swift` + `MileageDistanceCore.swift`. Tests:
`test/domain/expenses/mileage_test.dart`, `mileage_rates_test.dart`,
`test/ui/features/expenses/widgets/mileage_dialog_test.dart`,
`mileage_vehicles_section_test.dart`, `test/data/services/road_distance_test.dart`, and
`native_tests/apple/Tests/MileageDistanceTests`.

## Distance by road asks Apple Maps only on Apple devices, only on a tap, with no location permission, entitlement or key

Get distance is offered where `ChannelRoadDistance.isAvailable` (iOS, iPadOS, macOS; never the
web), and sends nothing until the user taps it with both From and To filled. Android, Windows,
Linux and the web have no button: the distance is typed, as before.

The native half geocodes the two address strings with `CLGeocoder.geocodeAddressString`
(one request at a time, From then To, as Apple's guidance on rate limits asks), turns each
placemark into an `MKMapItem`, and asks `MKDirections` for one automobile route; the answer is
`routes.first.distance` in metres. What goes to Apple is the two addresses and nothing else;
nothing goes to our server.

Why none of this needs a permission, an entitlement or a key (checked against Apple's
documentation on 2026-12-15):

- **No location permission, no `NSLocation*` usage string.** Neither call reads where the
  device is: forward geocoding turns a string into a place, and the route is between two
  map items made from those places (never `MKMapItem.forCurrentLocation()`). Location
  authorization guards location *data* from `CLLocationManager`; `CLGeocoder`'s and
  `MKDirections`' documentation names no authorization requirement. The iOS Info.plist's one
  `NSLocationWhenInUseUsageDescription` is Stripe Terminal's (in-person payments) and is
  untouched by this.
- **No Maps capability or entitlement.** Apple's "Configuring Maps support" says the Maps
  capability is "only applicable to custom routing apps on iOS" (apps that *provide*
  directions to Maps), and "you don't need to add the Maps capability to a macOS app to be
  able to use the MapKit framework". The old macOS `com.apple.developer.maps` entitlement is
  deprecated since 10.11: "Using Maps no longer requires an entitlement". No
  `MKDirectionsApplicationSupportedModes` either; that key registers a routing app.
- **No network entitlement to add.** The sandboxed macOS app already has
  `com.apple.security.network.client` (both `Release.entitlements` and
  `DebugProfile.entitlements`); iOS needs none.
- **No API key.** MapKit and Core Location are Apple's own frameworks; Swift autolinks them
  from `import`, so no project linking change either.

`CLGeocoder` is deprecated in iOS / macOS 26 ("Use MapKit": `MKGeocodingRequest`), but the
deployment targets are iOS 15 and macOS 12, so it compiles without a warning and keeps
working; moving to `MKGeocodingRequest` when the targets reach 26 is a drop-in for the
`place` step.

## What Dart sends, what it gets back, and what each failure tells the user

One channel, `invoice_ninja/mileage_distance`:

- `distance {from, to, unit}` answers `{metres, distance}`: the route in metres, and in the
  trip's unit (`km` / `mi`) to a tenth as text ("42.3"), so no binary fraction reaches Dart's
  `Decimal`. `MileageDistanceCore.request` refuses blank or over-300-character addresses and an
  unknown unit (`invalid`).
- `cancel` stops the request in flight; a new `distance` replaces the one before. The dialog
  also ignores a late answer (`_ask` counter), so a Cancel always wins even if Apple answers.
- Errors come back as a `PlatformException` code that `MileageDistanceCore.failure` chose:
  `offline` (no connection: a URL error anywhere in the underlying-error chain, or
  `CLError.network`, which is also how Core Location reports its rate limit), `not_found` (no
  placemark, `geocodeFoundNoResult` / `PartialResult`, MapKit's `placemarkNotFound` /
  `directionsNotFound`), `cancelled`, and `failed` for anything else (MapKit's throttling
  among them). The dialog shows each as its own line under the field and leaves the distance
  for typing; cancelled shows nothing.

A distance from Apple Maps is kept in metres too, so switching to a vehicle that counts in
the other unit converts it (`metresIn`, the same sum as the Swift side) instead of keeping a
number in the wrong unit. Typing over it, or changing From or To, drops the "By road, from
Apple Maps" line.

The Swift that needs no framework (`MileageDistanceCore.swift`, Foundation only) is compiled
by `native_tests/apple` through a symlink, as `docs/native-tests.md` describes, and
`MileageDistanceCoreTests` pins the error constants against the real `CLError` / `MKError`
values. The half that calls Apple (`MileageDistance.swift`) is shared by both Runners: the
macOS project compiles it from `ios/Runner`, as it does `HomeWidgetsBridge.swift`.

## A vehicle sets the trip's unit, rate and start; each vehicle is its own settings path

The vehicles live in `company_user.settings.flutter_mileage.vehicles`, an object keyed by
vehicle id, the user's own for the company (`docs/user-settings-storage.md`). Every change is
one patch through `MileageVehiclesController`: a saved vehicle is
`MileageDefaults.vehiclePatch` (only its own path), a removal `removeVehiclePatch`, the
default `defaultVehiclePatch`, where trips start `startAddressPatch`. So editing one vehicle
never drops another, even one just added on another device. The settings card saves as each
change is made: these are not company fields, so the page's Save is not theirs.

The trip charges the vehicle's preset (or its own rate) in the preset's unit. A rate picked
or typed in the dialog is saved with the vehicle on Apply (the "Saved with Ford Transit when
you apply" line says so first); a trip that charged the vehicle as stored writes nothing to
it. The rate and unit last used (`flutter_mileage.rate` / `unit`) are still written on every
Apply, for builds from before vehicles.

## A rate carries its currency, and a trip charges it in the expense's, converted or not at all

A preset's rate is in its own currency (`MileageRatePreset.currencyId`: the IRS's dollars,
HMRC's pounds). A vehicle's own rate is in the currency it was entered in, stored as
`currency_id` on the vehicle: the company's when typed in Expense Settings, the expense's
when typed in the dialog, the preset's when "Distance in" converted a published rate. A
vehicle stored before currencies has none and is read as the company's
(`MileageVehicle.rateCurrencyId`); so is the rate last used (`flutter_mileage.currency_id`).

The trip dialog charges in the expense's currency. A rate in another currency is converted
with `crossCurrencyRate` over the statics' rates against the dollar, the same source the
expense form uses to seed its invoice-currency exchange rate, to four places, and the field
says "Converted from $0.725 / mi (IRS 2026, Jan–Jun)". With no exchange rate for either currency the
field is left empty with a warning asking for the rate in the expense's currency: a dollar
rate is never charged as euros. A rate typed there is the trip's own, in the expense's
currency, and is saved with the vehicle in that currency.

## An answer is for the addresses it was asked about

Changing From or To (typed, Trip to client, or a vehicle that starts elsewhere) while Apple Maps
is being asked cancels the request and drops its answer, so a distance never lands under
addresses it doesn't belong to.

## A unit change converts the rate and the distances, never relabels them

"Distance in" on a vehicle with a published rate converts the rate (0.725 a mile is 0.4505
a kilometre, `mileageRateIn`), makes it the vehicle's own and says what it was converted
from. In the trip dialog a unit change (a vehicle switch, a preset in the other unit)
converts the distance: one from Apple Maps from its metres, a typed one or the odometer
readings to a tenth (`mileageDistanceIn`).

Each conversion starts from the value as it was entered (typed, or the vehicle's), in the unit
it was entered in (`_Entered`), never from the last conversion: each way rounds, so 100 km at
0.30 (30.00) went to 62.1 mi at 0.4828 (29.98) and back to 99.9 km at 0.3 (29.97). Switching
back now gives exactly what was typed. Pinned by `mileage_dialog_test` › switching back gives
exactly what was typed.

## The default vehicle is written out whenever it would otherwise move

With none chosen the default is the first vehicle by name, so a vehicle that sorts ahead,
or the remembered one being saved next to a new one, would take it silently.
`MileageVehiclesController` simulates each save and writes `default_vehicle_id` whenever
the default would move: the first vehicle saved, one that sorts ahead, and an untick of "Use
this vehicle unless I pick another" on the default (which hands it to the next vehicle, so
the untick sticks). While the remembered vehicle is still only shown, any save that adds a
vehicle or makes one the default writes it too, so "My vehicle" is not replaced.

## The rate last used becomes the first vehicle, under a fixed id

A store from before vehicles holds only `rate` and `unit`. `withRememberedVehicle` shows them
as one vehicle ("My vehicle") under the fixed id `remembered`, so every device that shows it
shows the same one and saving it on one is the vehicle the others read. It is stored only
when saved or used. Removing it (or the last vehicle) also clears `rate` and `unit`, or it
would come straight back.

## A tiered rate is picked by band for each trip; the app never adds up the year

HMRC (55p for the first 10,000 business miles, then 25p) and the CRA (first 5,000 km, then
less) charge by how far the year has gone. The app does not track a vehicle's yearly total
to move bands itself: the user's distance can come from trips the app never saw, other
devices and years. Instead the band is a choice on the trip (a segmented control under the
rate when the preset has bands, `mileagePresetBands`), and the vehicle keeps the last band
picked. France's barème is per fiscal horsepower (`mileagePresetHorsepowers`), a property of
the vehicle, chosen in its editor; a trip is charged at the first band's coefficient, as
`MileageRatePreset.rate` documents.

## A rate that changed during the year is one preset per part, and the shipped id keeps its number

The IRS raised its rate in July 2026, so 2026 is two presets, each with the months it is for
(`MileageRatePreset.months`): `us_irs_2026` (January to June, 72.5 cents) and
`us_irs_2026_jul` (76 cents). Every place that names the year adds the months
(`mileagePresetYear`: "IRS 2026, Jan–Jun"). `us_irs_2026` first shipped as the whole year's
(invoiceninja/app#284); it kept its id and its rate, because a saved vehicle holds the id and
an id never changes what it charges.

Check every authority again in the last week of December (the IRS and Canada's Department of
Finance announce the next year's then), in late June for a change to the US rate, and in April
for the UK and France.

## The rate for the trip's own date is offered, never charged by itself

In January a vehicle is still on last year's rate, and a trip entered late is for a day the
vehicle's rate was not for. `MileageRatePreset.period` says which days a preset is for (the
UK's year runs from 6 April to 5 April), and `mileageRatePresetOn` finds the same rate for
another day: same authority, vehicle, place and band. Where there is none (a year before the
table, or France's scale, published the spring after) nothing is offered.

- **On the trip** (`MileageDialog.date`, the expense's date): a line under the rate names the
  rate for that day, with Use. The amount doesn't change until it is tapped. A rate the user
  typed is never questioned.
- **A newer rate taken this way is saved with the vehicle; an older one is the trip's only**
  (`_isTripOnly`), and the line under it says so. Otherwise one trip from December would take
  the vehicle back to last year's rate for every trip after it.
- **On a vehicle** (Expense Settings, and Vehicles in the dialog): a line under one on an
  earlier rate names today's, with Use. Only ever a newer one. Tests pass `today`, since the
  table gets a newer rate every year.
- A new vehicle starts on today's rate, not the first in the table: next year's is in it from
  December.

## Where a trip starts, and Trip to client

From starts as the vehicle's own start address, else the one in Expense Settings ("Trips
start from"), else the company's address on one line; the line under the field names which.
Typing in From keeps it from following a vehicle switch.

Trip to client fills To with the expense's client's shipping address, else its billing
address. With no client on the expense it opens a client picker (searching the server too,
`ClientPickerField`), each time it is tapped, so the trip can go to another client; the
picked client fills To and becomes the expense's client on Apply (`MileageResult.client`,
set only while the expense still has none) through `ExpenseEditViewModel.selectClient`, the
same path as the form's Client field, so the invoice currency and exchange rate are seeded
the same way. A client with no address fills nothing but is still set. Typing a different To
afterwards drops the picked client: the trip no longer goes there.

An expense that has a client never offers the picker, even when that client was not loaded
within the dialog's 2 s at open (`showMileageDialog`): Trip to client loads it on the tap
(`MileageDialog.loadClient`) and, if it still can't be had, says so under To ("isn't on this
device yet") rather than let the trip go to another client.

A distance by road is between the From and To it was asked for: a vehicle switch or edit
that moves From clears it and its "By road" line. "Trips start from" in Expense Settings is
not reseeded from the store while its field has the focus or a save is pending (the store
holds it trimmed), the "Another address" choice is kept as screen state when the field is
cleared, and a save still pending when the screen closes is written without notifying.

## A resize across the breakpoint moves the form, never rebuilds it

The trip dialog and the vehicle editor are full screen below `Breakpoints.wide` and an
`AlertDialog` above it. Each holds its form under one `GlobalKey` (`_formKey`, `_bodyKey`), and
From / To sit in one `Flex` whose direction flips (as `FormFieldPair` does), so a fold or a
window resize keeps the field being typed in, its focus, keyboard and a half-typed "12."
(docs/foldables.md). Pinned by `mileage_dialog_test` › a resize across the breakpoint keeps the
field being typed in, and its twin in `mileage_vehicles_section_test`.

## The published-rate menu fits a phone at any text size

In a window under `Breakpoints.wide`, or above 1.5× text, a preset's rate goes under its name,
not beside it, and each row's words are capped at what the window leaves (260 at most): side
by side at 2× on a 390 px phone the rows ran past the screen and cut the rate off
(`mileage_rate_picker_test`).

## Deviations from the approved mockups

- Field actions (Vehicles, Trip to client, Get distance) sit at the end of the line under
  their field, next to the source note, not on the label line: the app's labels are drawn by
  `LabeledField`, whose `trailing` takes only an icon button, and under Compact density there
  is no label line at all.
- "Trips start from" is a radio pair (company address / another address) with a field for
  the other, not a dropdown: two choices are a radio group (CLAUDE.md § Forms).
- Trip to client on an expense with no client opens a small dialog holding the app's client
  picker rather than a popover menu, so it searches the server and works the same on touch.
- The rate presets of other countries are submenus of the picker (`SubmenuButton`), as the
  mockup's chevrons suggest, without the one-line summary under each country.
