# Native tests

Companion to CLAUDE.md § Integration tests. The unit tests of the app's native code — the
iOS and macOS widgets, the Live Activity and the menu bar timer (Swift), the Android widgets,
timer notification and share intake (Kotlin), and the Windows and Linux runners (C++) — what
each suite covers, how CI runs it, how to run it here, and what is still untested and why.
The Dart side of the same features is tested by `flutter test`; the Android release build is
launched by `docs/android-launch-smoke.md`.

## Native logic gets a native unit test that CI runs on the platform it ships on

| Suite | Where | Runs in CI | Run it here |
|---|---|---|---|
| Swift, macOS | `native_tests/apple` (XCTest, `swift test`) | `apple-macos` | `tools/native_tests_apple.sh macos` |
| Swift, iOS Simulator | the same package, scheme `HomeWidgetsTests` | `apple-ios` | `tools/native_tests_apple.sh ios` |
| Kotlin, app | `android/app/src/test` (JUnit, Robolectric) | `build-android-foss` | `cd android && ./gradlew :app:testDebugUnitTest` |
| Kotlin, store_services | `packages/store_services/android/src/test` | `build-android` | `cd android && ./gradlew :store_services:testDebugUnitTest` |
| C++, both runners | `native_tests/cpp` (one executable, one macro) | `build-windows`, `build-linux` | `tools/native_tests_cpp.sh` |
| Android release build | `tools/check_android_launch.sh` step 4b | `android-smoke` | needs an emulator; see that doc |

Each step fails its job on a failed test or a crash (a Swift trap, a Kotlin exception, an
ASan or UBSan report). None is `continue-on-error`, and `test/lint/native_tests_wiring_test.dart`
fails if a step goes missing. The Apple jobs wait for the cheap Linux gates; a job that never
gets a runner is cancelled, not passed, so a missing Apple runner can't make a failure look
green. On this shared Mac run every one of them through the heavy-job lock, one at a time
(`flutter build apk --config-only` first, once, for Gradle).

What they found when they were written, each fixed with its test failing first:

- A time far in the future in the snapshot trapped the widget, the Live Activity and the
  menu bar timer on an `Int(...)` conversion; a NaN total from Dart trapped the menu bar.
- A task with a long description kept the Live Activity from starting at all (over
  ActivityKit's 4 KB).
- A timer with no start (0) showed as running since 1970 on both platforms' Timer widget.
- One mistyped row in Dart's menu bar state dropped every timer, total or word with it.
- A huge version number wrapped to an old one on Android (2^32 + 1 read as 1).
- `HomeWidgets.parseDate` read "2026-02-31" as 3 March.
- Linux `setContentSize` cast a NaN size to `gint`.
- A Windows tray tooltip could be cut inside an emoji.
- A queued command whose id was no file name was written where the app never looks
  (Swift and Kotlin).

## The Apple package compiles the shipping files through symlinks, every one of them

`native_tests/apple/Sources/HomeWidgets` is one symlink per `ios/HomeWidgets/*.swift`,
`Sources/MenuBar` links the five menu bar files from `macos/Runner` (AppKit only, no Flutter),
and `Sources/MileageDistance` links `ios/Runner/MileageDistanceCore.swift`, the Foundation-only
half of Get distance (`docs/mileage-distance.md`; the half that calls Apple Maps needs Flutter
and a network, so it is type-checked, not run), and `Sources/FolderAccess` links
`macos/Runner/NinjaFolderAccess.swift`, the folder bookmark behind After Emailing an Invoice's
save (`docs/after-emailing.md`). `Sources/Activity` links `macos/Runner/NinjaActivityCore.swift`, automatic timesheets' span builder and browser list (`docs/automatic-timesheets.md`), and `Sources/SystemSearch` links
`ios/Runner/SystemSearchCore.swift`, the pure half of records in Spotlight
(`docs/system-search.md`), and `Sources/FocusFilter` links `ios/Runner/FocusFilterCore.swift`, the Focus filter's file (`docs/focus-filter.md`; the intent itself needs the system's Focus settings). The package builds them as modules, as the extension and the Runner do, so a test reaches
`internal` with `@testable import` and runs exactly what ships; nothing is copied. A new Swift
file in the extension gets its link in the same commit (`ln -s ../../../../ios/HomeWidgets/X.swift`);
the wiring lint fails until it has one.

- `HomeWidgetsBundle.swift`'s `@main` is under `#if !NATIVE_TESTS`, which only the package
  defines: a library can't have an entry point.
- The iPhone-only files are `#if os(iOS)`, so `swift test` on a Mac compiles them to nothing,
  and `LiveActivityTests` is `#if os(iOS)` too. The iOS run is `xcodebuild test` on the
  package with the shared scheme `.swiftpm/xcode/xcshareddata/xcschemes/HomeWidgetsTests.xcscheme`
  (Xcode makes no test scheme for a library product on its own) and the newest iOS runtime's
  first iPhone, so the image's own default device never matters.
- Neither run builds the Flutter app or opens its window, which is why `apple-macos` can run
  them on a hosted runner with no Metal device (the app itself can't launch there).
- `ninja_parity_test.dart` hashes `NinjaMenuBarIcon.swift` and `NinjaMenuBarMoves.swift`:
  the tests read them, never change them.
- `tools/widget_snapshot_contract.sh` still runs in `apple-ios`: it is the golden-fixture
  contract with Dart; these are the edges around it.

What it covers: every widget view (Business snapshot, Needs attention, Running timer) drawn
in every family it offers — to a bitmap with `ImageRenderer` on the iOS Simulator, and laid
out in an `NSHostingView` on a Mac, where `ImageRenderer` now and then returns no image on
CI's hosted runner (no GPU, no display) for a view that drew the run before; the layout still
runs every body, which `testRenderEvaluatesTheBody` checks — from every golden fixture, none, signed out,
too new, locked and right to left, the fixture's day, a month on and a year before, every
figure, period and Hide amounts choice, with a Stop queued, and from 150 malformed snapshots;
every Live Activity face (`TimerCardBody`, `TimerSmall`, `TimerExpandedBody`, `TimerMinimal`,
`TimerActivityCard`) for running, two and three timers, "Still on it?", App Lock, every sync
line, stopped elsewhere and every `NinjaMove`, light and dark; every `NinjaBeat`;
`TimerFace`'s mode, names, badge and pose; the menu bar's menu built from Dart's state, locked
and unlocked, with each choice sent back with what it names; every cast pick at every hour,
the no-repeat rule, the specials, and every move's last pose and frames.
And Get distance's arguments, metres in each unit, the answer Dart reads and what each Core
Location / MapKit error means (`MileageDistanceCoreTests`, in the macOS run: Foundation only,
the same code on both platforms), with its error constants pinned to Apple's.
And a picked folder's bookmark: it resolves to the folder and holds access until stopped,
follows a rename, and refuses a folder that is gone or a bookmark that is not one
(`NinjaFolderAccessTests`).
And records in Spotlight: only the app's own record link opens a result, an item from Dart is
bounded (title, keywords, a stamp that is no date) or dropped (another company's domain, no
link), the Core Spotlight item carries only what Dart sent with its 30-day expiry, and the
ledger agrees with an index only when it carries its client state and never holds a title
(`SystemSearchCoreTests`).

## A widget view reads its family through drawnFamily, never widgetFamily alone

WidgetKit's `widgetFamily` environment value is read-only from outside a widget, so a test
could only ever draw the small family. Every widget view reads
`drawnFamily ?? widgetFamily` (`WidgetViews.swift`): `drawnFamily` is nil in the app and the
extension and set only by `WidgetRenderTests`. A new view that switches on the family does
the same, or its medium and large layouts go undrawn by the tests.

## Anything read from the snapshot or from Dart's state is bounded before it is used

The snapshot is written by the app, but read by processes the app can't restart: a widget, a
Live Activity, a notification. "Every field optional" was not enough — a value of the right
type can still trap the code that uses it. So:

- **Swift**: `WidgetJSON.date` takes a time only between 1970 (exclusive) and the year
  275760 (8.64e15 ms), finite; `WidgetJSON.int` clamps to ±2^53; `WidgetJSON.ms` turns a
  date back into ms without a trap. `Int(Double)` traps on NaN, infinity or past `Int.max`,
  and `Date` arithmetic downstream of a 1e300 ms time reached one in `stopKey`, `sinceMs`
  and the Today sum.
- **Kotlin**: `optEpochMs`, `optCount` and `optVersion` (`WidgetSnapshot.kt`) read through a
  double. The JVM's org.json (the unit tests') wraps a number past `Long` while Android's
  saturates it, so a test of `optLong` checks behaviour no device has; through a double both
  agree.
- **Menu bar**: `State.init` drops one bad row, not the list (`as? [[String: Any]]` failed
  whole on one mistyped element); times are bounded like the widgets'; a NaN or negative
  total is unknown (`—`), and `format` never goes below `0:00` or traps.

The sweeps (`SnapshotDecodingTests`, `MalformedInputTest`) replace every value of every
fixture, one at a time, with each wrong type and extreme (null, "", 0, -1, 1e300, Int64.max,
arrays, objects, 10,000-character strings) and with nothing, then decode and use the result
every way the widgets and notification do. A new field gets swept for free; a new reader of
the snapshot should be added to `exercise`.

## The Live Activity's state is fitted under ActivityKit's 4 KB

`Activity.request` and `update` refuse a content state over 4 KB, and the activity then never
shows: the app's `start` swallows the error. A task's description is its title, and can be
paragraphs. `TimerActivityState.make` and `merging` call `fitted()`: every name is cut to 80
characters (each is drawn on one line, `lineLimit(1)`, so nothing visible is lost) and then
halved until the encoded state is under 3.5 KB. `testTheStateStaysUnderActivityKitsLimitWithLongNames`
was 36,646 bytes before.

## Android: plain JVM tests for decoding and files, Robolectric for anything drawn or posted

- Decoders, models, layouts, the command queue (`WidgetStore` takes a folder), share naming
  (`ShareNames`, with a fake MIME table — the JVM and Robolectric have none) and the intake
  filter (`SharedIntake`) are plain JUnit with org.json. Fixtures are read from
  `../../test/fixtures/home_widgets` (Gradle runs from `android/app`).
- `WidgetRenderTest` binds each provider with `ShadowAppWidgetManager.addBoundWidget`, sets
  its size in the options and calls its `render`, and `getViewFor` applies the RemoteViews as
  a launcher would: a call the layout can't take fails here instead of on a home screen as
  "Can't load widget". Sizes: every launcher cell from 1×1 to 4×4 and below the minimum.
- `TimerNotificationRenderTest` writes a snapshot, calls `TimerNotifications.update` and reads
  the posted notification on Android 8, 13 and 15, and sends the buttons' broadcasts through
  the manifest's real receivers. Not Android 16 yet: Robolectric's SDK 36 needs a Java 21 test
  JVM, and the jobs build on 17; the Live Update path runs on the API 36 emulator instead
  (step 4b below).
- Robolectric tests run with `application = Application::class`: the manifest's
  `FlutterApplication` loads `libflutter.so`, which the JVM can't.
- `isIncludeAndroidResources` is on, for the app's layouts and strings. Robolectric and
  `androidx.test:core` are `testImplementation`, never on the release classpath the FOSS job
  checks.

## The Android smoke posts the timer notification from a snapshot on a real emulator

Step 4b of `tools/check_android_launch.sh` runs the R8-shrunk release code that the JVM tests
can't: each widget provider's `APPWIDGET_UPDATE`, the rollover and the widget's Stop (with
nothing to name) into a cold process; then a snapshot made from `v1_timer.json` with times
around now, written into `no_backup/home_widgets` as the app's own (root, `chown`,
`restorecon`), a `TICK` broadcast, and `dumpsys notification` must list id 7301; then the
notification's own Stop for that timer, and 7302 (the stopped card) must follow. On API 36
that is the Live Update's `ProgressStyle`.

That Stop is a shell broadcast, not the notification's PendingIntent, so no tap stands behind
it and Android 12+ refuses the drain's foreground service from the background
(`ForegroundServiceStartNotAllowedException`, logged as "Drain service not started"). The
step checks that refusal's fallback (`TimerDrainService.start`): the command stays queued for
the app's next run, the stopped card shows, nothing crashes. Then it makes the app exempt from
battery optimization (`dumpsys deviceidle whitelist +pkg`), one of Android's documented
exemptions, as a tap's PendingIntent is another, and the same Stop must start the drain and
see it end. `aRefusedDrainKeepsTheStopQueuedForTheNextRun` (Robolectric) checks the fallback on
the JVM: the command kept, the record `LATER`, the card still posted. A refused start leaves a
service record behind that `dumpsys activity services` still lists, so the step force-stops
before waiting on a drain. The files are removed after, so no later step reads
a snapshot it didn't write. No step places a widget on a home screen: `cmd appwidget` can only
grant binding, and a launcher's pin dialog is not something to drive in CI; the drawing is
`WidgetRenderTest`'s.

## The C++ runners' pure logic lives in headers the test executable includes

`native_tests/cpp` builds one executable from the runners' own headers — no Flutter, Win32
or GTK — with a one-macro framework (`check.h`): nothing to download, and no exceptions
(the Windows runner builds without them). MSVC builds it with the runner's `/W4 /WX`; GCC
with `-Werror` and ASan and UBSan. The headers:

- `windows/runner/hang_detector.h`: the freeze rules `HangWatchdog::Tick` used to hold
  inline — 12 s without a heartbeat, or with every heartbeat saying a frame is stuck, only
  while shown; a stuck frame counts only while heartbeats arrive; one report per episode; a
  tick counts for at most 2 s. The watchdog keeps the clocks, the CPU marks and the files.
- `windows/runner/tray_text.h`: the menu label (`&` doubled, a tab a space, the time after a
  tab), the icon size check, and `TrayFit`, which cuts a tooltip or notice before a split
  surrogate pair.
- `native/activity_core.h`: automatic timesheets' span builder, shared by both runners and
  tested case by case as the Mac's (`docs/automatic-timesheets.md`), and what a quit keeps,
  read back whole or not at all.
- `windows/runner/activity_programs.h`: how a Windows program is named, and which are the lock
  screen or a screen saver.
- `linux/runner/activity_windows.h`: which desktop file a Linux window belongs to, and the
  windows that say they show web pages.
- `linux/runner/window_size.h`: `setContentSize`'s guard, now the same as Windows'.
- `linux/runner/running_copy_request.h`: the request a second copy sends the running one, and
  its parse (whole, NUL-ended, this screen).

The Linux runner and the test are C++17. A test file is
added to `CMakeLists.txt`, which the wiring lint checks.

## The Linux recorder runs against a real X server

`tools/native_tests_linux_desktop.sh` (`build-linux`, about a minute and a half) builds
`linux/runner/activity_recorder.cc` with the address and undefined-behaviour sanitizers and
runs it under Xvfb, with made-up programs and stand-ins for logind and the lock screen on two
buses of its own (`native_tests/linux_desktop/recorder_run.cc`). It holds what no unit test
can: that no browser's title is kept, not through a dialog or a tools window either, that a
start under a locked screen records nothing, and that losing the system's bus does not end the
app. Breaking each of those rules in turn fails it.

## What is not tested natively, and why

- **The intents' `perform()` and the App Intents shortcuts** write to the App Group and post
  Darwin notifications; their command shapes are tested (`TimerCommand`, the stop keys), the
  writing is the shared `WidgetFiles.queueCommand`, tested on a temporary folder.
- **`TimerActivity.swift`'s `reconcile`** drives ActivityKit, which a Simulator test can't
  request activities from; its state is `TimerActivityState`, which is tested.
- **The iOS `AppDelegate`** (share intake, barcode scanner, Stripe Terminal) and the Share
  Extension need the Flutter engine or an extension host; their naming rules match Android's
  `ShareNames`, which is tested.
- **The macOS `RunnerTests` target** is hosted in the app, which can't launch without Metal on
  CI; its `TEST_HOST` also still names `admin.app` (the product is `Invoice Ninja.app`).
- **Windows' `TrayTimer::BuildMenu`, window placement and spell checker, and Linux's
  `secret_service.cc`** need Win32, COM or a D-Bus session; Windows' tray is put through
  `tools/tray_smoke` and Linux's keyring failure through `check_linux_keyring_failure.sh`.
- **Android's `TimerDrainService` and `AppEngine`** need a Flutter engine; the smoke runs them.
